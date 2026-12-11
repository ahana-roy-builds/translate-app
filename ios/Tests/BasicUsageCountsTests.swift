import FirebaseAnalytics
import XCTest
@testable import LocalLingo

@MainActor
final class BasicUsageCountsTests: XCTestCase {
    private final class Spy: UsageReporting {
        var metrics: [BasicMetric] = []
        var events: [UsageEvent] = []
        var modes: [AnalyticsCollectionMode] = []
        func setCollection(_ mode: AnalyticsCollectionMode) { modes.append(mode) }
        func reset() {}
        func logBasic(_ metric: BasicMetric) { metrics.append(metric) }
        func log(_ event: UsageEvent, parameters: [String: String]) { events.append(event) }
    }

    /// Explicitly opt in on a dedicated test installation. This sends three test events to GA4.
    func testBasicOnlyWithLiveFirebaseWhenRequested() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SPEAK_DUET_LIVE_BASIC"] == "1")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.ahanaroy.speakduet")
        let reporter = try XCTUnwrap(FirebaseUsageReporter(onboardingFinished: true))
        // Restore the real installation’s choice after using isolated preferences for this test.
        defer { _ = ProductAnalytics(defaults: .standard, reporter: reporter,
                                     onboardingFinished: OnboardingStore().isComplete) }
        let suite = "SpeakDuet.LiveBasicTest." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let analytics = ProductAnalytics(defaults: store, reporter: reporter, onboardingFinished: false)
        analytics.finishOnboarding(basic: true, advanced: false)
        XCTAssertTrue(analytics.basicEnabled)
        XCTAssertFalse(analytics.isEnabled)
        let counts = try XCTUnwrap(analytics.basic)
        for _ in 0..<3 {
            counts.showBase(.history)
            counts.showBase(nil)
        }
        // Let the SDK apply consent and process queued measurement work.
        try await Task.sleep(for: .seconds(5))
        XCTAssertTrue(Analytics.appInstanceID() == nil, "The SDK exposed an app-instance ID with analytics storage denied.")
    }

    func testFinishCommitsBothChoicesAndNeverReplaysEarlierActivity() {
        for (basicOn, detailedOn) in [(false, false), (false, true), (true, false), (true, true)] {
            let store = UserDefaults(suiteName: UUID().uuidString)!
            let spy = Spy()
            let product = ProductAnalytics(defaults: store, reporter: spy, onboardingFinished: false)
            product.setEnabled(true)
            product.setBasicEnabled(true)
            product.basic?.backgrounded()
            product.record(.pairDownloadStarted)
            product.basic?.record(.visit(.history))
            XCTAssertTrue(spy.events.isEmpty)
            XCTAssertTrue(spy.metrics.isEmpty)
            XCTAssertEqual(spy.modes, [.off])
            product.finishOnboarding(basic: basicOn, advanced: detailedOn)
            XCTAssertEqual(spy.modes.last, detailedOn ? .advanced : basicOn ? .basic : .off)
            let r = ConversationRecord(id: UUID(), createdAt: .now, updatedAt: .now, languageA: "en-US",
                                       languageB: "es-ES", title: "private", turns: [])
            let session = TalkAnalyticsSession.open(r, origin: .new, recorder: product)
            session?.listening(layout: .manual)
            let first = UUID()
            session?.committed(first, speaker: .local, layout: .manual, endpoint: nil)
            session?.committed(first, speaker: .local, layout: .manual, endpoint: nil)
            session?.committed(UUID(), speaker: .traveler, layout: .manual, endpoint: nil)
            XCTAssertEqual(spy.events.contains(.talkTwoWayConversation), detailedOn)
            XCTAssertEqual(spy.metrics.filter { $0 == .conversation(.twoWay) }.count, basicOn ? 1 : 0)
            XCTAssertEqual(spy.metrics.filter { $0 == .conversation(.firstTranslation) }.count, basicOn ? 1 : 0)
            let restored = ProductAnalytics(defaults: store, reporter: spy)
            XCTAssertEqual(restored.basicEnabled, basicOn)
            XCTAssertEqual(restored.isEnabled, detailedOn)
        }
    }

    func testScreenCountsAndSettingsWithdrawal() {
        let store = UserDefaults(suiteName: UUID().uuidString)!
        let spy = Spy()
        let analytics = ProductAnalytics(defaults: store, reporter: spy)
        analytics.setBasicEnabled(true)
        analytics.basic?.showBase(.history)
        let sheet = UUID()
        analytics.basic?.present(.paywall, id: sheet)
        analytics.basic?.backgrounded()
        analytics.basic?.dismiss(sheet)
        XCTAssertEqual(spy.metrics, [.visit(.history), .visit(.paywall), .background(.paywall), .visit(.history)])
        analytics.setEnabled(true)
        analytics.setEnabled(false)
        XCTAssertEqual(spy.modes.last, .basic)
        analytics.setBasicEnabled(false)
        analytics.basic?.backgrounded()
        XCTAssertEqual(spy.metrics.count, 4)
        XCTAssertEqual(spy.modes.last, .off)
    }

    func testUpgradeDoesNotTransferLegacyCounterPermissionToGoogle() {
        let store = UserDefaults(suiteName: UUID().uuidString)!
        store.set(Data("{}".utf8), forKey: "SpeakDuet.BasicCounts.v1")
        store.set(true, forKey: "SpeakDuet.UsageSharing.enabled")
        let analytics = ProductAnalytics(defaults: store, reporter: Spy())
        XCTAssertFalse(analytics.basicEnabled)
        XCTAssertTrue(analytics.isEnabled)
        XCTAssertNil(store.object(forKey: "SpeakDuet.BasicCounts.v1"))
    }
}
