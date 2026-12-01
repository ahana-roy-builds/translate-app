import Combine
import Foundation

enum TranslationAccessState: Equatable {
    case unrestricted, subscriptionRequired
    case subscribed(until: Date, isTrial: Bool), billingGrace(until: Date)
    case clockChanged

    var allowsTranslation: Bool {
        switch self {
        case .unrestricted, .subscribed, .billingGrace: true
        default: false
        }
    }

    var message: String {
        switch self {
        case .unrestricted: "Translation access is available."
        case .subscriptionRequired: "Choose a plan or restore your subscription to translate."
        case let .subscribed(until, isTrial): "\(isTrial ? "Subscription trial" : "Subscription") active until \(until.formatted(date: .abbreviated, time: .omitted))."
        case let .billingGrace(until): "Access continues until \(until.formatted(date: .abbreviated, time: .omitted)) while Apple retries payment."
        case .clockChanged: "Check your iPhone’s date and time to verify translation access."
        }
    }
}

@MainActor
protocol TranslationAuthorizing: AnyObject {
    func authorizeTranslation() throws
}

@MainActor
final class TranslationAccessManager: ObservableObject, TranslationAuthorizing {
    @Published private(set) var state: TranslationAccessState = .subscriptionRequired
    @Published var requestsPaywall = false
    private let now: () -> Date
    private let isRequired: Bool
    private var entitlement = ProEntitlement()
    private var subscriptionObservation: AnyCancellable?
    private var timerTask: Task<Void, Never>?
    private var highestObservedTime: Date?

    init(
        subscription: any SubscriptionEntitlementObserving,
        isRequired: Bool,
        now: @escaping () -> Date = Date.init,
        runsTimer: Bool = true
    ) {
        self.now = now
        self.isRequired = isRequired
        subscriptionObservation = subscription.entitlementUpdates.sink { [weak self] value in
            self?.entitlement = value
            self?.refresh()
        }
        refresh()
        if runsTimer {
            timerTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { break }
                    self?.refresh()
                }
            }
        }
    }

    deinit { timerTask?.cancel() }

    func refresh() {
        guard isRequired else { state = .unrestricted; return }
        let current = now()
        let clockMovedBack = highestObservedTime.map { current < $0.addingTimeInterval(-300) } ?? false
        highestObservedTime = max(highestObservedTime ?? current, current)
        if let expiry = entitlement.expirationDate, entitlement.hasPro, expiry > current,
           !clockMovedBack {
            state = entitlement.state == .gracePeriod
                ? .billingGrace(until: expiry)
                : .subscribed(until: expiry, isTrial: entitlement.isTrial)
            return
        }
        state = clockMovedBack ? .clockChanged : .subscriptionRequired
    }

    func authorizeTranslation() throws {
        refresh()
        guard state.allowsTranslation else {
            requestsPaywall = true
            throw PipelineError.server(state.message)
        }
    }
}
