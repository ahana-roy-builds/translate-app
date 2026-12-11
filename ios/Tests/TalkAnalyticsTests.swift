import AVFoundation
import XCTest
@testable import LocalLingo

@MainActor
final class TalkAnalyticsTests: XCTestCase {
    private func conversation() -> ConversationRecord {
        let now = Date()
        return ConversationRecord(id: UUID(), createdAt: now, updatedAt: now,
            languageA: "en-US", languageB: "es-ES", title: "private title", turns: [])
    }

    private func turn(_ sequence: Int, speaker: SpeakerSide) -> ConversationTurn {
        let traveler = speaker == .traveler
        return ConversationTurn(id: UUID(), sequence: sequence, speaker: speaker,
            sourceLocale: traveler ? "en-US" : "es-ES", targetLocale: traveler ? "es-ES" : "en-US",
            sourceText: "private source", translatedText: "private translation", userEdited: false,
            createdAt: Date(), entities: [], route: .local, recognitionConfidence: nil)
    }

    func testManualTypedReviewCommitsOnceWithoutReportingMicrophoneUse() async throws {
        let spy = TalkUsageSpy()
        let settings = SettingsStore(defaults: spy.defaults)
        settings.value.autoSpeak = false
        settings.value.routing = .localOnly
        settings.value.saveHistoryOnDevice = false
        let engines = TypedTalkTestEngine()
        let history = HistoryStore(local: LocalHistoryStore(inMemory: true))
        let manual = ConversationOrchestrator(audio: AudioCaptureService(),
            local: LocalConversationPipeline(recognition: engines, translation: engines),
            online: OnlineConversationPipeline(client: UnavailableOnlineTranslationClient()) { nil },
            playback: PlaybackService(synthesis: engines), settings: settings, network: NetworkStatus(),
            subscription: SubscriptionManager(isEnabled: false, defaults: spy.defaults), history: history)
        manual.analytics = spy.makeAnalytics()
        manual.configure()
        defer { manual.endSession() }

        func wait(for state: ConversationState) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while manual.state != state {
                guard ContinuousClock.now < deadline else {
                    throw PipelineError.server("Expected \(state), observed \(manual.state)")
                }
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        manual.submitTyped("hello", speaker: .traveler)
        try await wait(for: .confirming(.traveler))
        manual.discardPending()
        XCTAssertTrue(spy.events.isEmpty)
        for speaker in [SpeakerSide.traveler, .local] {
            manual.submitTyped("hello", speaker: speaker)
            try await wait(for: .confirming(speaker))
            manual.approvePending()
            manual.approvePending()
            try await wait(for: .ready(speaker.other))
        }
        manual.replayLast()
        try await wait(for: .ready(.traveler))
        XCTAssertEqual(spy.events.map(\.event), [.talkTurnLatency, .talkFirstSuccessfulTurn, .talkTurnLatency,
                                                .talkTwoWayConversation, .talkReplay])
        XCTAssertTrue(spy.events.allSatisfy { $0.fields["layout"] == "manual" })
        XCTAssertNil(spy.events.first { $0.event == .talkFirstSuccessfulTurn }?.fields["elapsed_bucket"])
        XCTAssertTrue(history.conversations.isEmpty)
    }

    func testErrorOutcomesCarryOnlyAllowlistedCategories() throws {
        let spy = TalkUsageSpy()
        let analytics = spy.makeAnalytics()
        let talk = try XCTUnwrap(TalkAnalyticsSession.open(conversation(), origin: .new, recorder: analytics))
        let cases: [(PipelineError, UsageOutcome, UsageOutcome)] = [
            (.permissionDenied, .talkOtherError, .talkPermissionDenied),
            (.assetsUnavailable("private asset"), .talkRecognitionFailed, .talkAssetsUnavailable),
            (.noSpeech, .talkTranslationFailed, .talkNoSpeech),
            (.server("private recognition"), .talkRecognitionFailed, .talkRecognitionFailed),
            (.malformedResponse, .talkTranslationFailed, .talkTranslationFailed),
            (.unsupportedLocale("private locale"), .talkOtherError, .talkOtherError)
        ]
        for (error, fallback, expected) in cases {
            talk.failed(error, layout: .manual, fallback: fallback)
            let logged = try XCTUnwrap(spy.events.last)
            XCTAssertEqual(logged.event, .talkError)
            XCTAssertEqual(logged.fields, ["outcome": expected.rawValue, "layout": "manual", "language_pair": "en-US_es-ES"])
        }
    }

    func testModeSwitchUsesSameClockAndCountsDistinctCorrectedTurns() throws {
        let spy = TalkUsageSpy()
        let analytics = spy.makeAnalytics()
        let record = conversation()
        let talk = try XCTUnwrap(TalkAnalyticsSession.open(record, origin: .new, recorder: analytics))
        let start = ContinuousClock.now
        talk.listening(layout: .faceToFace, at: start)
        let manual = try XCTUnwrap(TalkAnalyticsSession.open(record, origin: .continuation, recorder: analytics))
        manual.listening(layout: .manual, at: start.advanced(by: .seconds(10)))
        let first = UUID()
        let endpoint = start.advanced(by: .seconds(18))
        let result = endpoint.advanced(by: .seconds(2))
        manual.committed(first, speaker: .local, layout: .manual, endpoint: endpoint, translatedAt: result)
        manual.corrected(first, speaker: .traveler, layout: .manual)
        talk.committed(first, speaker: .local, layout: .sideBySide, endpoint: endpoint, translatedAt: result)
        talk.replayed(layout: .sideBySide)
        talk.committed(UUID(), speaker: .traveler, layout: .sideBySide, endpoint: nil)
        XCTAssertEqual(spy.count(.talkTwoWayConversation), 0)
        talk.committed(UUID(), speaker: .local, layout: .sideBySide, endpoint: nil)
        talk.committed(UUID(), speaker: .local, layout: .sideBySide, endpoint: nil)
        XCTAssertEqual(spy.events.map(\.event), [.talkListeningStarted, .talkTurnLatency, .talkFirstSuccessfulTurn,
                                                .talkReplay, .talkTwoWayConversation])
        let firstEvent = try XCTUnwrap(spy.events.first { $0.event == .talkFirstSuccessfulTurn })
        XCTAssertEqual(firstEvent.fields, ["language_pair": "en-US_es-ES", "layout": "manual", "elapsed_bucket": "15_to_29s"])
        XCTAssertEqual(spy.events.first { $0.event == .talkTurnLatency }?.fields["elapsed_bucket"], "under_5s")
    }

    func testSavedMonitoredTurnQualifiesOnceAcrossRestarts() throws {
        let spy = TalkUsageSpy()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        func openStore() -> LocalHistoryStore {
            let local = LocalHistoryStore(directory: directory)
            XCTAssertNil(local.persistenceError)
            XCTAssertEqual(local.storageDirectoryURL, directory)
            return local
        }
        var record = conversation()
        let first = turn(0, speaker: .traveler)
        do {
            let analytics = spy.makeAnalytics()
            let talk = try XCTUnwrap(TalkAnalyticsSession.open(record, origin: .new, recorder: analytics))
            talk.committed(first.id, speaker: first.speaker, layout: .manual, endpoint: nil)
            record.talkMilestones = talk.milestones
            record.updatedAt = first.createdAt
            HistoryStore(local: openStore()).saveTurn(first, in: record)
        }
        let reply = turn(1, speaker: .local)
        do {
            let local = openStore()
            var saved = try XCTUnwrap(local.record(id: record.id))
            XCTAssertEqual(saved.talkMilestones?.firstTurn, true)
            let analytics = spy.makeAnalytics()
            let talk = try XCTUnwrap(TalkAnalyticsSession.open(saved, origin: .history, recorder: analytics))
            talk.replayed(layout: .manual)
            talk.corrected(UUID(), speaker: .local, layout: .manual)
            XCTAssertEqual(spy.count(.talkHistoryResumed), 0)
            XCTAssertEqual(spy.count(.talkTwoWayConversation), 0)
            talk.committed(reply.id, speaker: reply.speaker, layout: .manual, endpoint: nil)
            saved.talkMilestones = talk.milestones
            saved.updatedAt = reply.createdAt
            HistoryStore(local: local).saveTurn(reply, in: saved)
        }
        var corrected = reply
        corrected.translatedText = "corrected private translation"
        do {
            let local = openStore()
            var saved = try XCTUnwrap(local.record(id: record.id))
            XCTAssertEqual(saved.talkMilestones?.twoWay, true)
            XCTAssertEqual(saved.talkMilestones?.listened, false)
            let analytics = spy.makeAnalytics()
            let talk = try XCTUnwrap(TalkAnalyticsSession.open(saved, origin: .history, recorder: analytics))
            talk.listening(layout: .faceToFace)
            talk.corrected(reply.id, speaker: reply.speaker, layout: .faceToFace)
            saved.talkMilestones = talk.milestones
            saved.updatedAt = Date()
            // Live history may also contain a turn the user chose not to save.
            saved.turns.append(turn(2, speaker: .local))
            HistoryStore(local: local).saveTurn(corrected, in: saved, correcting: true)
        }
        let restored = try XCTUnwrap(openStore().record(id: record.id))
        XCTAssertEqual(restored.turns, [first, corrected])
        XCTAssertEqual(restored.talkMilestones?.twoWay, true)
        XCTAssertEqual(restored.talkMilestones?.listened, true)
        let analytics = spy.makeAnalytics()
        let talk = try XCTUnwrap(TalkAnalyticsSession.open(restored, origin: .history, recorder: analytics))
        talk.listening(layout: .sideBySide)
        talk.committed(UUID(), speaker: .local, layout: .manual, endpoint: nil)
        XCTAssertEqual(spy.count(.talkListeningStarted), 1)
        XCTAssertEqual(spy.count(.talkFirstSuccessfulTurn), 1)
        XCTAssertEqual(spy.count(.talkTwoWayConversation), 1)
        XCTAssertEqual(spy.count(.talkHistoryResumed), 3)
        for event in spy.events.dropFirst() {
            XCTAssertEqual(Set(event.fields.keys), ["layout"])
        }
    }

    func testConsentChangeSuppressesInflightTurnAndHistoricalConversions() throws {
        let spy = TalkUsageSpy()
        let analytics = spy.makeAnalytics(enabled: false)
        var record = conversation()
        XCTAssertNil(TalkAnalyticsSession.open(record, origin: .new, recorder: analytics))
        analytics.setEnabled(true)
        let talk = try XCTUnwrap(TalkAnalyticsSession.open(record, origin: .new, recorder: analytics))
        let first = turn(0, speaker: .traveler)
        talk.committed(first.id, speaker: first.speaker, layout: .manual, endpoint: nil)
        record.turns = [first]
        record.talkMilestones = talk.milestones
        analytics.setEnabled(false)
        analytics.setEnabled(true)
        talk.committed(UUID(), speaker: .local, layout: .manual, endpoint: .now)
        XCTAssertNil(talk.milestones)
        let restored = try XCTUnwrap(TalkAnalyticsSession.open(record, origin: .history, recorder: analytics))
        restored.committed(UUID(), speaker: .local, layout: .manual, endpoint: nil)
        XCTAssertEqual(spy.events.map(\.event), [.talkFirstSuccessfulTurn, .talkHistoryResumed])
        XCTAssertNil(spy.events.first?.fields["elapsed_bucket"])
    }

    func testLegacyHistoryAndSeparateConversationsCannotSupplyMissingSpeaker() throws {
        let spy = TalkUsageSpy()
        let analytics = spy.makeAnalytics()
        var legacy = conversation()
        legacy.turns = [turn(0, speaker: .local)]
        let data = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("talkMilestones"))
        let restored = try TalkAnalyticsSession.open(JSONDecoder().decode(ConversationRecord.self, from: data),
                                                      origin: .history, recorder: analytics)
        restored?.corrected(legacy.turns[0].id, speaker: .traveler, layout: .manual)
        restored?.committed(UUID(), speaker: .traveler, layout: .manual, endpoint: nil)
        for side in [SpeakerSide.traveler, .local] {
            let talk = try XCTUnwrap(TalkAnalyticsSession.open(conversation(), origin: .new, recorder: analytics))
            let id = UUID()
            talk.unresolvedTurn(id)
            XCTAssertEqual(spy.count(.talkTwoWayConversation), 0)
            talk.corrected(id, speaker: side, layout: .sideBySide)
            talk.corrected(id, speaker: side.other, layout: .sideBySide)
        }
        XCTAssertEqual(spy.events.map(\.event), [.talkHistoryResumed, .talkFirstSuccessfulTurn, .talkFirstSuccessfulTurn])
    }
}

@MainActor
private final class TypedTalkTestEngine: SpeechRecognitionEngine, TranslationEngine, SpeechSynthesisEngine {
    func prepare(locale: Locale) async throws {}
    func start(locale: Locale, onPartial: @escaping @MainActor (Transcript) -> Void) async throws {
        XCTFail("Typed input started recognition")
    }
    func append(_ buffer: AVAudioPCMBuffer) throws { XCTFail("Typed input supplied audio") }
    func finish() async throws -> Transcript { throw PipelineError.noSpeech }
    func availability(source: Locale.Language, target: Locale.Language) async -> ComponentReadiness { .ready }
    func prepare(source: Locale.Language, target: Locale.Language) async throws {}
    func translate(_ text: String, source: Locale.Language, target: Locale.Language) async throws -> String { "hola" }
    func isVoiceAvailable(locale: Locale) -> Bool { true }
    func speak(_ text: String, locale: Locale, rate: Float) async throws {}
    func play(data: Data, format: String?) async throws {}
    func cancel() {}
}
