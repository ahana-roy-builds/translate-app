import Foundation

enum CountedScreen: String, CaseIterable {
    case tour, history, settings, paywall, account, share, manual
    case connectPhones = "connect_phones", connectedPhones = "connected_phones"
    case faceToFace = "face_to_face", sideBySide = "side_by_side", packs = "language_packs"
}

enum ConversationCounter: String {
    case started = "conversation_started", firstTranslation = "first_translation"
    case twoWay = "two_way_conversation", historyResumed = "history_resumed"
}

/// Only these names can reach GA4 through the Basic Analytics path.
enum BasicMetric: Equatable {
    case visit(CountedScreen), background(CountedScreen), conversation(ConversationCounter)
    case setupComplete, tourComplete

    var eventName: String {
        switch self {
        case .visit(let screen): "basic_visit_" + screen.rawValue
        case .background(let screen): "basic_background_" + screen.rawValue
        case .conversation(let outcome): "basic_" + outcome.rawValue
        case .setupComplete: "basic_setup_complete"
        case .tourComplete: "basic_tour_complete"
        }
    }
}

@MainActor
final class BasicUsageCounts {
    private let reporter: any UsageReporting
    private(set) var active = false
    private(set) var revision = 0
    private var baseScreen: CountedScreen?
    private var overlays: [(UUID, CountedScreen)] = []
    private var screen: CountedScreen? { overlays.last?.1 ?? baseScreen }

    init(reporter: any UsageReporting) { self.reporter = reporter }

    func setActive(_ enabled: Bool) {
        guard active != enabled else { return }
        active = enabled
        revision += 1
    }

    func showBase(_ next: CountedScreen?) {
        let previous = screen
        baseScreen = next
        if let screen, previous != screen { record(.visit(screen)) }
    }

    func present(_ next: CountedScreen, id: UUID) {
        guard !overlays.contains(where: { $0.0 == id }) else { return }
        let previous = screen
        overlays.append((id, next))
        if screen != previous { record(.visit(next)) }
    }

    func dismiss(_ id: UUID) {
        let previous = screen
        overlays.removeAll { $0.0 == id }
        if let screen, screen != previous { record(.visit(screen)) }
    }

    func backgrounded() {
        if let screen { record(.background(screen)) }
    }

    func countConversation(_ event: ConversationCounter) { record(.conversation(event)) }

    func record(_ metric: BasicMetric) {
        if active { reporter.logBasic(metric) }
    }
}
