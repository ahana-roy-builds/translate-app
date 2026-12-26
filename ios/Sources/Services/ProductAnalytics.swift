import Combine
import FirebaseAnalytics
import FirebaseCore
import Foundation
import StoreKit

enum UsageLayout: String {
    case faceToFace = "face_to_face", sideBySide = "side_by_side", manual
    case connectedPhones = "connected_phones"
}

enum UsagePlan: String { case monthly, annual }

enum UsageEvent: String, CaseIterable {
    case onboardingCompleted = "onboarding_completed"
    case pairDownloadStarted = "pair_download_started"
    case pairDownloadFinished = "pair_download_finished"
    case tourStarted = "tour_started"
    case tourCompleted = "tour_completed"
    case tourSkipped = "tour_skipped"
    case layoutOpened = "layout_opened"
    case historyOpened = "history_opened"
    case talkListeningStarted = "listening_started"
    case talkFirstSuccessfulTurn = "first_translation"
    case talkTwoWayConversation = "two_way_conversation"
    case talkTurnLatency = "turn_latency"
    case talkPaused = "listening_paused"
    case talkError = "conversation_error"
    case talkReplay = "translation_replayed"
    case talkHistoryResumed = "history_resumed"
    case paywallPresented = "paywall_presented"
    case planSelected = "plan_selected"
    case purchaseAttempt = "checkout_started"
    case purchaseResult = "checkout_result"
    case restoreResult = "restore_result"
    case connectOpened = "connect_phones_opened"
    case partnerConnected = "partner_connected"
    case connectionInterrupted = "connection_interrupted"
    case partnerReconnected = "partner_reconnected"
    case connectionEnded = "connection_ended"
}

enum UsageOutcome: String, Codable {
    case alreadyReady = "already_ready", downloaded, manual
    case success, failure, cancelled, pending, unverified, trial, paid, restored
    case noEntitlement = "no_entitlement"
    case talkUserPause = "user_pause", talkSilencePause = "silence_pause", talkInterruption = "interruption"
    case talkPermissionDenied = "permission_denied", talkAssetsUnavailable = "assets_unavailable"
    case talkNoSpeech = "no_speech", talkRecognitionFailed = "recognition_failed"
    case talkTranslationFailed = "translation_failed", talkOtherError = "other_error"
}

enum AnalyticsCollectionMode { case off, basic, advanced }

@MainActor
protocol UsageReporting: AnyObject {
    func setCollection(_ mode: AnalyticsCollectionMode)
    func logBasic(_ metric: BasicMetric)
    func reset()
    func log(_ event: UsageEvent, parameters: [String: String])
}

@MainActor
final class ProductAnalytics: ObservableObject {
    private enum Key {
        static let enabled = "SpeakDuet.UsageSharing.enabled"
        static let revision = "SpeakDuet.UsageSharing.revision"
        static let basic = "SpeakDuet.UsageSharing.basicGA4"
    }

    @Published private(set) var isEnabled: Bool
    @Published private(set) var basicEnabled: Bool
    private var onboardingFinished: Bool
    private(set) var consentRevision: Int
    let basic: BasicUsageCounts?
    let isAvailable: Bool
    private let defaults: UserDefaults
    private let reporter: (any UsageReporting)?

    init(defaults: UserDefaults, reporter: (any UsageReporting)?, onboardingFinished: Bool = true) {
        self.basic = reporter.map { BasicUsageCounts(reporter: $0) }
        self.defaults = defaults
        self.reporter = reporter
        self.onboardingFinished = onboardingFinished
        isAvailable = reporter != nil
        consentRevision = defaults.integer(forKey: Key.revision)
        isEnabled = onboardingFinished && reporter != nil && defaults.bool(forKey: Key.enabled)
        basicEnabled = onboardingFinished && reporter != nil && defaults.bool(forKey: Key.basic)
        // A previous first-party counter choice did not authorize sending its events to GA4.
        defaults.removeObject(forKey: "SpeakDuet.BasicCounts.v1")
        reporter?.setCollection(mode)
        basic?.setActive(basicEnabled)
    }

    private var mode: AnalyticsCollectionMode {
        if isEnabled { return .advanced }
        return basicEnabled ? .basic : .off
    }

    func finishOnboarding(basic: Bool, advanced: Bool) {
        guard !onboardingFinished else { return }
        onboardingFinished = true
        update(basic: basic, advanced: advanced)
    }

    func setBasicEnabled(_ value: Bool) { update(basic: value, advanced: isEnabled) }
    func setEnabled(_ value: Bool) { update(basic: basicEnabled, advanced: value) }

    private func update(basic newBasic: Bool, advanced: Bool) {
        guard onboardingFinished, isAvailable else { return }
        // Write both choices even when both are off (including after an interrupted legacy setup).
        defaults.set(newBasic, forKey: Key.basic)
        defaults.set(advanced, forKey: Key.enabled)
        let previous = mode
        if isEnabled != advanced {
            consentRevision += 1
            defaults.set(consentRevision, forKey: Key.revision)
        }
        basicEnabled = newBasic
        isEnabled = advanced
        basic?.setActive(newBasic)
        if previous != mode {
            if previous != .off {
                reporter?.setCollection(.off)
                reporter?.reset()
            }
            if mode != .off { reporter?.setCollection(mode) }
        }
    }

    func record(_ event: UsageEvent, pair: LanguagePair? = nil, layout: UsageLayout? = nil,
                outcome: UsageOutcome? = nil, elapsed: TimeInterval? = nil, plan: UsagePlan? = nil) {
        guard isEnabled else { return }
        var fields: [String: String] = [:]
        if let pair { fields["language_pair"] = pair.traveler.code + "_" + pair.local.code }
        fields["layout"] = layout?.rawValue
        fields["outcome"] = outcome?.rawValue
        fields["plan"] = plan?.rawValue
        if let elapsed, elapsed.isFinite, elapsed >= 0 {
            fields["elapsed_bucket"] = switch elapsed {
            case ..<5: "under_5s"
            case ..<15: "5_to_14s"
            case ..<30: "15_to_29s"
            case ..<60: "30_to_59s"
            default: "60s_or_more"
            }
        }
        reporter?.log(event, parameters: fields)
    }
}

@MainActor
final class FirebaseUsageReporter: UsageReporting {
    private enum Channel: String {
        case development, testflight, appStore = "app_store", unknown
    }

    private var releaseChannel: Channel?
    private var collecting = false
    private var pending: [(UsageEvent, [String: String])] = []

    init?(onboardingFinished: Bool, bundle: Bundle = .main) {
        guard let url = bundle.url(forResource: "GoogleService-Info", withExtension: "plist"),
              let options = FirebaseOptions(contentsOfFile: url.path),
              options.bundleID == bundle.bundleIdentifier else { return nil }
        // Older builds could enable collection on Welcome. Override that persisted SDK
        // setting before configuring Firebase when an upgrade resumes unfinished setup.
        if !onboardingFinished { Analytics.setAnalyticsCollectionEnabled(false) }
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        #if DEBUG
        releaseChannel = .development
        #else
        Task {
            guard let result = try? await AppTransaction.shared, case let .verified(app) = result else {
                resolveChannel(.unknown)
                return
            }
            switch app.environment {
            case .production: resolveChannel(.appStore)
            case .sandbox: resolveChannel(.testflight)
            case .xcode: resolveChannel(.development)
            default: resolveChannel(.unknown)
            }
        }
        // Keep offline startups responsive, even if StoreKit takes a long time to respond.
        Task {
            try? await Task.sleep(for: .seconds(2))
            if releaseChannel == nil { resolveChannel(.unknown) }
        }
        #endif
    }

    private func resolveChannel(_ channel: Channel) {
        releaseChannel = channel
        guard collecting else { return }
        Analytics.setDefaultEventParameters(["release_channel": channel.rawValue])
        for (event, fields) in pending { log(event, parameters: fields) }
        pending.removeAll()
    }

    func logBasic(_ metric: BasicMetric) {
        guard collecting else { return }
        Analytics.logEvent(metric.eventName, parameters: nil)
    }

    func setCollection(_ mode: AnalyticsCollectionMode) {
        let enabled = mode != .off
        collecting = enabled
        if !enabled { Analytics.setAnalyticsCollectionEnabled(false) }
        Analytics.setConsent([.analyticsStorage: mode == .advanced ? .granted : .denied,
                              .adStorage: .denied, .adUserData: .denied, .adPersonalization: .denied])
        if enabled, let releaseChannel {
            Analytics.setDefaultEventParameters(["release_channel": releaseChannel.rawValue])
        }
        if !enabled { pending.removeAll() }
        if enabled { Analytics.setAnalyticsCollectionEnabled(true) }
    }

    func reset() { Analytics.resetAnalyticsData() }

    func log(_ event: UsageEvent, parameters: [String: String]) {
        guard collecting else { return }
        if releaseChannel == nil {
            pending.append((event, parameters))
            if pending.count >= 32 { resolveChannel(.unknown) }
            return
        }
        var fields = parameters
        fields["release_channel"] = releaseChannel?.rawValue
        Analytics.logEvent(event.rawValue, parameters: fields)
    }
}

#if DEBUG
/// UI journeys can exercise the choice even with a different bundle ID. They never contact GA4.
@MainActor
final class UITestUsageReporter: UsageReporting {
    func setCollection(_ mode: AnalyticsCollectionMode) {}
    func logBasic(_ metric: BasicMetric) {}
    func reset() {}
    func log(_ event: UsageEvent, parameters: [String: String]) {}
}
#endif
