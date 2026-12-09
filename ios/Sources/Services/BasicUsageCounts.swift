import Combine
import Foundation
import StoreKit

enum CountedScreen: String, CaseIterable {
    case welcome, preparation, tour, history, settings, paywall, account, share, manual
    case primaryLanguage = "primary_language", partnerLanguage = "partner_language"
    case faceToFace = "face_to_face", sideBySide = "side_by_side", packs = "language_packs"

}

enum SetupMilestone: String {
    case welcome, primaryLanguage = "primary_language", partnerLanguage = "partner_language", preparation, ready
    case tourComplete = "tour_complete", firstTranslation = "first_translation"
}

enum ConversationCounter: String {
    case started = "conversation_started", firstTranslation = "first_translation"
    case twoWay = "two_way_conversation", historyResumed = "history_resumed"
}

struct CountPacket: Codable, Equatable, Sendable {
    let id: String
    let metric: String
    var count: Int
    let day: Int
    let build: String
    var channel: String
}

@MainActor
final class BasicUsageCounts: ObservableObject {
    typealias Upload = @Sendable (CountPacket) async throws -> Int
    private struct State: Codable {
        var choice: Bool?
        var eligibleInstall: Bool
        var noticePassed = false
        var acceptedDefault = false
        var milestones: Set<String> = []
        var pending: [CountPacket] = []
        var sealedID: String?
    }

    private static let key = "SpeakDuet.BasicCounts.v1"
    private let defaults: UserDefaults
    private let build: String
    private var channel: String
    private let upload: Upload?
    private var state: State
    private var approvedMarket = false
    private var sender: Task<Void, Never>?
    private var generation = 0
    var welcomeNoticeSeen = false
    private var baseScreen: CountedScreen?
    private var overlays: [(UUID, CountedScreen)] = []
    private var screen: CountedScreen? { overlays.last?.1 ?? baseScreen }
    @Published private(set) var enabled = false
    private(set) var revision = 0
    var available: Bool { upload != nil }
    var active: Bool { enabled && state.noticePassed }

    init(defaults: UserDefaults, build: String, channel: String, freshInstall: Bool,
         approvedMarket: Bool = false, upload: Upload?) {
        self.defaults = defaults
        self.build = build
        self.channel = channel
        self.upload = upload
        self.approvedMarket = approvedMarket
        if let data = defaults.data(forKey: Self.key) {
            state = (try? JSONDecoder().decode(State.self, from: data)) ?? State(eligibleInstall: false)
        } else {
            state = State(eligibleInstall: freshInstall)
        }
        updateEnabled()
        persist()
    }

    static func configured(defaults: UserDefaults, freshInstall: Bool) -> BasicUsageCounts {
        let bundle = Bundle.main
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let configured = bundle.object(forInfoDictionaryKey: "BASIC_USAGE_ENDPOINT") as? String ?? ""
        var transport: Upload?
        if let endpoint = URL(string: configured), endpoint.scheme == "https", endpoint.host != nil,
           endpoint.user == nil, endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil {
            transport = httpUpload(to: endpoint)
        }
        #if DEBUG && targetEnvironment(simulator)
        if configured == "http://127.0.0.1:5001/demo-speak-duet/us-central1/basicUsage", let url = URL(string: configured) {
            transport = httpUpload(to: url)
        }
        #endif
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests") {
            // The UI test fixture exercises both switches without uploading.
            return BasicUsageCounts(defaults: defaults, build: build, channel: "development", freshInstall: freshInstall,
                                    approvedMarket: true, upload: { _ in 204 })
        }
        #endif
        let result = BasicUsageCounts(defaults: defaults, build: build, channel: "unknown",
                                      freshInstall: freshInstall, upload: transport)
        guard transport != nil else { return result }
        #if DEBUG
        result.channel = "development"
        #else
        Task {
            if let transaction = try? await AppTransaction.shared, case let .verified(app) = transaction {
                switch app.environment {
                case .sandbox: result.resolveChannel("testflight")
                case .production: result.resolveChannel("app_store")
                default: break
                }
            }
        }
        #endif
        let codes = (bundle.object(forInfoDictionaryKey: "BASIC_USAGE_STOREFRONTS") as? String ?? "")
            .split(separator: " ").map(String.init)
        if !codes.isEmpty {
            Task {
                result.setMarketApproved(await Storefront.current.map { codes.contains($0.countryCode) } ?? false)
                for await storefront in Storefront.updates { result.setMarketApproved(codes.contains(storefront.countryCode)) }
            }
        }
        return result
    }

    static func httpUpload(to endpoint: URL) -> Upload {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpAdditionalHeaders = ["User-Agent": "SpeakDuetCounts"]
        config.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: config, delegate: CountsRedirectPolicy(), delegateQueue: nil)
        return { packet in
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(packet)
            let (_, response) = try await session.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode ?? 503
        }
    }

    private func resolveChannel(_ resolved: String) {
        channel = resolved
        for index in state.pending.indices where state.pending[index].build == build &&
            state.pending[index].channel == "unknown" && state.pending[index].id != state.sealedID {
            state.pending[index].channel = resolved
        }
        persist()
    }

    func setMarketApproved(_ approved: Bool) {
        // A late storefront lookup must not activate a switch that was shown off at Welcome.
        if approved && !approvedMarket && state.noticePassed && !enabled && state.choice == nil && !state.acceptedDefault { return }
        approvedMarket = approved
        updateEnabled()
        if active { schedule() }
        else if !approved { discardQueue() }
    }

    func confirmWelcome() {
        if state.noticePassed { return }
        state.acceptedDefault = enabled && state.choice == nil
        state.noticePassed = true
        if active { visited(.welcome) }
        persist()
    }

    func choose(_ value: Bool) {
        guard available else { return }
        let wasActive = active
        state.choice = value
        state.noticePassed = true
        updateEnabled()
        if !value { discardQueue() }
        else if !wasActive, let screen { visited(screen) }
        persist()
    }

    private func updateEnabled() {
        enabled = available && (state.choice ?? (state.eligibleInstall && approvedMarket))
    }

    private func discardQueue() {
        generation += 1
        revision += 1
        sender?.cancel()
        sender = nil
        state.pending.removeAll()
        state.sealedID = nil
        persist()
    }

    func showBase(_ next: CountedScreen?) {
        let previous = screen
        baseScreen = next
        if let screen, previous != screen { visited(screen) }
    }

    func present(_ next: CountedScreen, id: UUID) {
        guard !overlays.contains(where: { $0.0 == id }) else { return }
        let previous = screen
        overlays.append((id, next))
        if screen != previous { visited(next) }
    }

    func dismiss(_ id: UUID) {
        let previous = screen
        overlays.removeAll { $0.0 == id }
        if let screen, screen != previous { visited(screen) }
    }

    private func visited(_ screen: CountedScreen) {
        increment("visit_" + screen.rawValue)
        if let step = SetupMilestone(rawValue: screen.rawValue) { milestone(step) }
    }

    func backgrounded() {
        if screen == .welcome && welcomeNoticeSeen { confirmWelcome() }
        if let screen { increment("background_" + screen.rawValue) }
    }

    func milestone(_ step: SetupMilestone) {
        let name = step.rawValue
        guard active, step == .welcome || state.milestones.contains("welcome"),
              state.milestones.insert(name).inserted else { return }
        increment("setup_" + name)
    }

    func countConversation(_ event: ConversationCounter) { increment(event.rawValue) }

    private func increment(_ name: String) {
        guard active else { return }
        let day = Self.today
        state.pending.removeAll { $0.day < day - 2 }
        if let index = state.pending.firstIndex(where: { $0.metric == name && $0.day == day && $0.channel == channel &&
            $0.build == build && $0.id != state.sealedID && $0.count < 100 }) {
            state.pending[index].count += 1
        } else if state.pending.count < 256 {
            state.pending.append(CountPacket(id: UUID().uuidString.lowercased(), metric: name, count: 1,
                                            day: day, build: build, channel: channel))
        }
        persist()
        schedule()
    }

    private static var today: Int { Int(Date().timeIntervalSince1970 / 86400) }

    private func persist() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.key) }
    }

    func schedule() {
        guard sender == nil, active, !state.pending.isEmpty else { return }
        let current = generation
        sender = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            await self.drain(generation: current)
        }
    }

    private func drain(generation current: Int) async {
        guard let upload else { return }
        var delay = 5
        while current == generation, active, !Task.isCancelled, let packet = state.pending.first {
            if packet.day >= Self.today - 2 {
                state.sealedID = packet.id
                persist()
                let status = (try? await upload(packet)) ?? 503
                guard current == generation, !Task.isCancelled else { return }
                if status != 204 && status != 400 {
                    try? await Task.sleep(for: .seconds(delay))
                    delay = min(delay * 2, 300)
                    continue
                }
            }
            state.pending.removeAll { $0.id == packet.id }
            state.sealedID = nil
            persist()
            delay = 5
        }
        if current == generation { sender = nil }
    }
}

private final class CountsRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
