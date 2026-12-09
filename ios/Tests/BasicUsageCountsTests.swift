import XCTest
@testable import LocalLingo

@MainActor
final class BasicUsageCountsTests: XCTestCase {
    private let store = UserDefaults(suiteName: UUID().uuidString)!
    private actor Sink {
        var packets: [CountPacket] = []
        func send(_ value: CountPacket) -> Int { packets.append(value); return 204 }
    }
    private final class DetailedSpy: UsageReporting {
        var events: [UsageEvent] = []
        func setCollection(_ enabled: Bool) {}
        func reset() {}
        func log(_ event: UsageEvent, parameters: [String: String]) { events.append(event) }
    }
    private func service(fresh: Bool = true, approved: Bool = true, sink: Sink) -> BasicUsageCounts {
        BasicUsageCounts(defaults: store, build: "1", channel: "development", freshInstall: fresh,
                         approvedMarket: approved, upload: { await sink.send($0) })
    }

    func testIndependentChoicesAndConversationMilestones() async throws {
        for (basicOn, detailedOn) in [(false, false), (false, true), (true, false), (true, true)] {
            let sink = Sink()
            let basic = service(sink: sink)
            let spy = DetailedSpy()
            let product = ProductAnalytics(defaults: store, reporter: spy, basic: basic)
            basic.choose(basicOn)
            product.setEnabled(detailedOn)
            let r = ConversationRecord(id: UUID(), createdAt: .now, updatedAt: .now, languageA: "en-US",
                                       languageB: "es-ES", title: "private", turns: [])
            let session = TalkAnalyticsSession.open(r, origin: .new, recorder: product)
            session?.listening(layout: .manual)
            let first = UUID()
            session?.committed(first, speaker: .local, layout: .manual, endpoint: nil)
            session?.committed(first, speaker: .local, layout: .manual, endpoint: nil)
            session?.committed(UUID(), speaker: .traveler, layout: .manual, endpoint: nil)
            XCTAssertEqual(spy.events.contains(.talkTwoWayConversation), detailedOn)
            if basicOn { try await Task.sleep(for: .seconds(2.5)) }
            let packets = await sink.packets
            XCTAssertEqual(packets.filter { $0.metric == "two_way_conversation" }.map(\.count), basicOn ? [1] : [])
            XCTAssertEqual(packets.filter { $0.metric == "first_translation" }.map(\.count), basicOn ? [1] : [])
        }
    }

    func testWelcomeAndScreenMilestonesAndForegroundLoss() async throws {
        let sink = Sink()
        let basic = service(sink: sink)
        XCTAssertTrue(basic.enabled)
        basic.showBase(.welcome)
        basic.backgrounded()
        XCTAssertFalse(basic.active)
        basic.confirmWelcome()
        basic.showBase(.primaryLanguage)
        basic.showBase(.welcome)
        basic.showBase(.primaryLanguage)
        basic.showBase(.history)
        let sheet = UUID()
        basic.present(.paywall, id: sheet)
        basic.backgrounded()
        basic.dismiss(sheet)
        try await Task.sleep(for: .seconds(2.5))
        let totals = await sink.packets.reduce(into: [String: Int]()) { $0[$1.metric, default: 0] += $1.count }
        XCTAssertEqual(totals["setup_welcome"], 1)
        XCTAssertEqual(totals["visit_primary_language"], 2)
        XCTAssertEqual(totals["setup_primary_language"], 1)
        XCTAssertEqual(totals["background_paywall"], 1)
        XCTAssertNil(totals["background_welcome"])
    }

    func testRevocationDropsOfflineQueueAndPersistsAcrossRelaunch() async throws {
        let basic = BasicUsageCounts(defaults: store, build: "1", channel: "testflight", freshInstall: true,
                                    approvedMarket: true, upload: { _ in throw URLError(.notConnectedToInternet) })
        basic.confirmWelcome()
        basic.showBase(.history)
        try await Task.sleep(for: .seconds(2.2))
        basic.choose(false)
        let sink = Sink()
        let restarted = service(sink: sink)
        XCTAssertFalse(restarted.enabled)
        restarted.choose(true)
        restarted.showBase(.settings)
        try await Task.sleep(for: .seconds(2.3))
        let metrics = await sink.packets.map(\.metric)
        XCTAssertEqual(metrics, ["visit_settings"])
    }

    #if targetEnvironment(simulator)
    func testLoopbackFirebaseCollector() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SPEAK_DUET_EMULATOR_TEST"] == "1",
                          "Run with the local demo Firebase emulators to check the real HTTP transport.")
        let endpoint = URL(string: "http://127.0.0.1:5001/demo-speak-duet/us-central1/basicUsage")!
        let upload = BasicUsageCounts.httpUpload(to: endpoint)
        let packet = CountPacket(id: UUID().uuidString.lowercased(), metric: "visit_face_to_face", count: 1,
                                 day: Int(Date().timeIntervalSince1970 / 86400), build: "1", channel: "development")
        let first = try await upload(packet)
        let duplicate = try await upload(packet)
        XCTAssertEqual(first, 204)
        XCTAssertEqual(duplicate, 204)
    }
    #endif

    func testUpgradeAndUnknownMarketRemainOff() {
        let sink = Sink()
        let upgrade = service(fresh: false, sink: sink)
        XCTAssertFalse(upgrade.enabled)
        XCTAssertFalse(service(sink: sink).enabled)
        let unknown = BasicUsageCounts(defaults: UserDefaults(suiteName: UUID().uuidString)!, build: "1",
                                      channel: "development", freshInstall: true, upload: { _ in 204 })
        unknown.confirmWelcome()
        unknown.setMarketApproved(true)
        XCTAssertFalse(unknown.enabled)
        unknown.choose(true)
        XCTAssertTrue(unknown.active)
    }
}
