import XCTest
@testable import LocalLingo

@MainActor
final class ProductAnalyticsTests: XCTestCase {
    private final class Spy: UsageReporting {
        var collection: [Bool] = []
        var resets = 0
        var events: [(UsageEvent, [String: String])] = []
        func setCollection(_ enabled: Bool) { collection.append(enabled) }
        func reset() { resets += 1 }
        func log(_ event: UsageEvent, parameters: [String: String]) { events.append((event, parameters)) }
    }

    func testSharingStartsOffAndRevocationSurvivesRelaunch() {
        let store = UserDefaults(suiteName: UUID().uuidString)!
        let spy = Spy()
        let service = ProductAnalytics(defaults: store, reporter: spy)
        service.onboardingStarted()
        XCTAssertEqual(spy.collection, [false])
        XCTAssertTrue(spy.events.isEmpty)
        service.setEnabled(true)
        service.onboardingStarted()
        service.onboardingStarted()
        let fresh = ProductAnalytics(defaults: store, reporter: spy)
        XCTAssertTrue(fresh.isEnabled)
        XCTAssertEqual(fresh.consentRevision, service.consentRevision)
        fresh.onboardingStarted()
        XCTAssertEqual(spy.events.map(\.0), [.onboardingStarted])
        fresh.setEnabled(false)
        fresh.record(.planSelected, plan: .annual)
        fresh.setEnabled(false)
        XCTAssertEqual(spy.events.count, 1)
        XCTAssertEqual(spy.resets, 1)
        XCTAssertGreaterThan(fresh.consentRevision, service.consentRevision)
        let afterOptOut = ProductAnalytics(defaults: store, reporter: spy)
        XCTAssertFalse(afterOptOut.isEnabled)
        XCTAssertEqual(spy.collection, [false, true, true, false, false])
    }

    func testReportUsesFiniteCoarseFieldsWithNoFreeTextInputs() {
        let spy = Spy()
        let service = ProductAnalytics(defaults: UserDefaults(suiteName: UUID().uuidString)!, reporter: spy)
        service.setEnabled(true)
        service.record(.talkTurnLatency, pair: .init(traveler: .englishUS, local: .hindiIndia),
                       layout: .faceToFace, elapsed: 7.232)
        XCTAssertEqual(spy.events.first?.1, ["layout": "face_to_face", "language_pair": "en-US_hi-IN", "elapsed_bucket": "5_to_14s"])
        service.record(.purchaseResult, outcome: .trial, elapsed: .nan, plan: .monthly)
        XCTAssertEqual(spy.events.last?.1, ["outcome": "trial", "plan": "monthly"])
    }

    func testMissingSDKConfigurationCannotEnableSharing() {
        let service = ProductAnalytics(defaults: UserDefaults(suiteName: UUID().uuidString)!, reporter: nil)
        service.setEnabled(true)
        XCTAssertFalse(service.isAvailable)
        XCTAssertFalse(service.isEnabled)
    }
}
