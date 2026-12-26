import Combine
import WiFiAware
import XCTest
@testable import LocalLingo

@MainActor
final class NearbyConversationTests: XCTestCase {
    private final class Store: SubscriptionEntitlementObserving {
        @Published var entitlement = ProEntitlement()
        var entitlementUpdates: AnyPublisher<ProEntitlement, Never> { $entitlement.eraseToAnyPublisher() }
    }

    private final class Link: PhoneLink {
        var connected: ((UInt64, String) -> Void)?
        var received: ((PhoneMessage) -> Void)?
        var lost: (() -> Void)?
        var queue: [PhoneMessage] = []
        var attempts = 0

        func join(_ endpoint: WAEndpoint) { attempts += 1 }
        func start(role: PhoneRole, device: UInt64?) { attempts += 1 }
        func send(_ message: PhoneMessage) { queue.append(message) }
        func close() {}
    }

    private final class Microphone: PhoneListening {
        var active: UUID?
        var report: ((PhoneListeningEvent) -> Void)?
        var grants = 0
        var permissionGranted = true
        func requestPermission() async -> Bool { permissionGranted }
        func listen(for round: UUID, pair: LanguagePair, strategy: OnDeviceTranslationStrategy,
                    report: @escaping (PhoneListeningEvent) -> Void) {
            active = round
            self.report = report
            report(.listening)
        }
        func grant() { grants += 1 }
        func stop() { active = nil }
        func speak(_ original: String, _ translation: String) throws {
            let id = try XCTUnwrap(active)
            report?(.translating)
            report?(.result(PhoneTurn(id: id, original: original, translation: translation)))
        }
    }

    @MainActor
    private final class Voice: SpeechSynthesisEngine {
        var spoken: [String] = []
        var locale: Locale?
        var hold = false
        func isVoiceAvailable(locale: Locale) -> Bool { true }
        func speak(_ text: String, locale: Locale, rate: Float) async throws {
            spoken.append(text)
            self.locale = locale
            while hold { try await Task.sleep(for: .milliseconds(10)) }
        }
        func play(data: Data, format: String?) async throws {}
        func cancel() { hold = false }
    }

    @MainActor
    private final class Phone {
        let link = Link()
        let mic = Microphone()
        let voice = Voice()
        let store = Store()
        let access: TranslationAccessManager
        let history = HistoryStore(local: LocalHistoryStore(inMemory: true))
        let settings: SettingsStore
        let session: NearbyConversation
        let suite = UUID().uuidString

        init(pro: Bool, language: AppLanguage) {
            let defaults = UserDefaults(suiteName: suite)!
            settings = SettingsStore(defaults: defaults)
            settings.value.autoSpeak = false
            settings.value.defaultLanguage = language
            if pro { store.entitlement = ProEntitlement(state: .active, expirationDate: .distantFuture) }
            access = TranslationAccessManager(subscription: store, isRequired: true, runsTimer: false)
            session = NearbyConversation(settings: settings, access: access, history: history,
                analytics: ProductAnalytics(defaults: defaults, reporter: nil), link: link,
                microphone: mic, playback: PlaybackService(synthesis: voice), defaults: defaults)
            defaults.removePersistentDomain(forName: suite)
        }
    }

    @MainActor
    private final class Exchange {
        let host = Phone(pro: true, language: .englishUS)
        let guest = Phone(pro: false, language: .spanishSpain)

        func deliver() throws {
            for _ in 0..<32 {
                if host.link.queue.isEmpty && guest.link.queue.isEmpty { return }
                for (from, to) in [(host, guest), (guest, host)] where !from.link.queue.isEmpty {
                    let data = try JSONEncoder().encode(from.link.queue.removeFirst())
                    to.link.received?(try JSONDecoder().decode(PhoneMessage.self, from: data))
                }
            }
            XCTFail("Unexpected message loop")
        }

        func connect() throws {
            host.session.start(.host)
            guest.session.start(.guest, device: 1)
            host.link.connected?(2, "Guest")
            guest.link.connected?(1, "Host")
            try deliver()
            XCTAssertEqual(host.session.connection, .confirming)
            XCTAssertFalse(guest.session.active)
            host.session.accept()
            try deliver()
            XCTAssertTrue(guest.session.active)
        }

        func listen() async throws {
            host.session.resume()
            guest.session.resume()
            for _ in 0..<20 {
                await Task.yield()
                try deliver()
                if host.mic.active != nil && guest.mic.active != nil { break }
            }
            XCTAssertNotNil(host.mic.active)
            XCTAssertEqual(host.mic.active, guest.mic.active)
        }

        func claim(hostLevel: UInt8, guestLevel: UInt8) async throws {
            host.mic.report?(.speech(hostLevel))
            guest.mic.report?(.speech(guestLevel))
            try deliver()
            try await Task.sleep(for: .milliseconds(300))
            try deliver()
        }
    }

    func testJoinWaitsForHandshakeAndHostApprovalThenCanCancelAndRetry() async throws {
        let pair = Exchange()
        pair.host.session.start(.host)
        pair.guest.session.start(.guest, device: 1)
        // The system picker dismissed in under a second on both first and repeat joins.
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(pair.guest.session.connection, .joining)
        XCTAssertNil(pair.guest.session.remoteLanguage)
        XCTAssertFalse(pair.guest.session.active)
        pair.guest.session.resetSetup()
        pair.guest.link.connected?(1, "Late callback")
        XCTAssertTrue(pair.guest.link.queue.isEmpty)
        XCTAssertEqual(pair.guest.session.connection, .idle)
        pair.guest.session.start(.guest, device: 1)
        pair.guest.session.start(.guest, device: 2)
        XCTAssertEqual(pair.guest.link.attempts, 2)
        pair.guest.link.connected?(1, "Host")
        pair.host.link.connected?(2, "Guest")
        try pair.deliver()
        XCTAssertEqual(pair.guest.session.remoteLanguage, .englishUS)
        XCTAssertEqual(pair.guest.session.connection, .joining)
        XCTAssertEqual(pair.host.session.connection, .confirming)
        XCTAssertFalse(pair.guest.session.active)
        pair.host.session.accept()
        try pair.deliver()
        XCTAssertEqual(pair.guest.session.connection, .connected)
    }

    func testJoinRequiresSelectedPhoneAndIgnoresBackgroundSelection() {
        let guest = Exchange().guest
        guest.session.start(.guest)
        guest.session.setForeground(false)
        guest.session.start(.guest, device: 1)
        XCTAssertEqual(guest.link.attempts, 0)
        guest.session.setForeground(true)
        guest.session.start(.guest, device: 1)
        guest.link.connected?(2, "Different phone")
        XCTAssertEqual(guest.session.connection, .idle)
        XCTAssertNotNil(guest.session.error)
        XCTAssertTrue(guest.link.queue.isEmpty)
    }

    func testMatchingLanguagesCannotOpenASessionOrRememberAPhone() throws {
        let pair = Exchange()
        pair.host.session.remember = true
        pair.guest.session.language = .englishUS
        pair.host.session.start(.host)
        pair.guest.session.start(.guest, device: 1)
        pair.host.link.connected?(2, "Guest")
        pair.guest.link.connected?(1, "Host")
        try pair.deliver()
        pair.host.session.accept()
        try pair.deliver()
        for phone in [pair.host, pair.guest] {
            XCTAssertFalse(phone.session.active)
            XCTAssertNil(phone.session.lastDevice)
            XCTAssertNil(phone.mic.active)
            XCTAssertNil(phone.session.record)
        }
    }

    func testBothMustTapPlayAndMicrophoneDenialCanBeRetried() async throws {
        let pair = Exchange()
        try pair.connect()
        pair.host.session.resume()
        for _ in 0..<50 where !pair.guest.session.partnerReady {
            try await Task.sleep(for: .milliseconds(10))
            try pair.deliver()
        }
        XCTAssertTrue(pair.guest.session.partnerReady)
        XCTAssertNil(pair.host.mic.active)
        XCTAssertNil(pair.guest.mic.active)
        pair.guest.mic.permissionGranted = false
        pair.guest.session.resume()
        for _ in 0..<50 where pair.host.session.phase != .paused {
            try await Task.sleep(for: .milliseconds(10))
            try pair.deliver()
        }
        XCTAssertEqual(pair.host.session.phase, .paused)
        XCTAssertEqual(pair.guest.session.phase, .paused)
        XCTAssertNotNil(pair.guest.session.error)
        XCTAssertNil(pair.host.mic.active)
        XCTAssertNil(pair.guest.mic.active)
        pair.guest.mic.permissionGranted = true
        try await pair.listen()
        XCTAssertNil(pair.guest.session.error)
    }

    func testPausingDuringSimultaneousSpeechDiscardsLateRecognition() async throws {
        let pair = Exchange()
        try pair.connect()
        try await pair.listen()
        let oldID = try XCTUnwrap(pair.host.mic.active)
        let oldCallback = try XCTUnwrap(pair.host.mic.report)
        pair.host.mic.report?(.speech(70))
        pair.guest.mic.report?(.speech(70))
        try pair.deliver()
        pair.guest.session.pause()
        try pair.deliver()
        try await pair.listen()
        try await Task.sleep(for: .milliseconds(300))
        oldCallback(.result(PhoneTurn(id: oldID, original: "Old turn", translation: "Turno anterior")))
        try pair.deliver()
        for phone in [pair.host, pair.guest] {
            XCTAssertEqual(phone.mic.grants, 0)
            XCTAssertNotEqual(phone.mic.active, oldID)
            XCTAssertTrue(phone.session.record?.turns.isEmpty == true)
            XCTAssertEqual(phone.session.phase, .listening)
        }
    }

    func testTwentySecondsOfSilencePausesBothPhonesUntilTheyResume() async throws {
        let pair = Exchange()
        try pair.connect()
        try await pair.listen()
        let oldID = try XCTUnwrap(pair.host.mic.active)
        XCTAssertEqual(ContinuousModePolicy.silenceTimeout, 20)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(24))
        while pair.host.session.phase != .paused, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        try pair.deliver()
        for phone in [pair.host, pair.guest] {
            XCTAssertEqual(phone.session.phase, .paused)
            XCTAssertEqual(phone.session.connection, .connected)
            XCTAssertNil(phone.mic.active)
            XCTAssertTrue(phone.session.record?.turns.isEmpty == true)
        }
        XCTAssertEqual(pair.host.session.error, "Paused after 20 seconds of silence.")
        try await pair.listen()
        XCTAssertNotEqual(pair.host.mic.active, oldID)
    }

    func testHostAndFreeGuestCanEachSpeakConsecutivelyWithoutDuplicatingTurns() async throws {
        let pair = Exchange()
        pair.host.settings.value.saveHistoryOnDevice = true
        try pair.connect()
        try await pair.listen()
        for _ in 0..<2 {
            try await pair.claim(hostLevel: 74, guestLevel: 45)
            XCTAssertNil(pair.guest.mic.active)
            try pair.host.mic.speak("Hello", "Hola")
            try pair.deliver()
        }
        try await pair.claim(hostLevel: 40, guestLevel: 80)
        XCTAssertNil(pair.host.mic.active)
        try pair.guest.mic.speak("Gracias", "Thank you")
        try pair.deliver()
        let host = try XCTUnwrap(pair.host.session.record)
        let guest = try XCTUnwrap(pair.guest.session.record)
        XCTAssertEqual(host.turns.map(\.id), guest.turns.map(\.id))
        XCTAssertEqual(host.turns.map(\.speaker), [.traveler, .traveler, .local])
        XCTAssertEqual(guest.turns.map(\.speaker), [.local, .local, .traveler])
        XCTAssertEqual(pair.host.history.conversations.first?.turns.count, 3)
        XCTAssertEqual(pair.host.history.conversations.first?.pairedConversation, true)
        XCTAssertTrue(pair.guest.history.conversations.isEmpty)
        XCTAssertEqual(pair.host.mic.grants, 2)
        XCTAssertEqual(pair.guest.mic.grants, 1)
        XCTAssertFalse(pair.guest.access.state.allowsTranslation)
        pair.host.session.disconnect()
        try pair.deliver()
        XCTAssertEqual(pair.guest.session.connection, .ended)
        XCTAssertNil(pair.guest.mic.active)
        XCTAssertNil(pair.guest.session.lastDevice)
        pair.guest.session.disconnect()
        pair.host.session.configure(saved: host)
        try pair.connect()
        XCTAssertEqual(pair.host.session.record?.turns.count, 3)
        XCTAssertEqual(pair.guest.session.record?.turns.count, 0)
    }

    func testOnlyTheReceivingPhoneSpeaksAndBothMicsWaitForPlayback() async throws {
        let pair = Exchange()
        pair.guest.settings.value.autoSpeak = true
        pair.guest.voice.hold = true
        defer { pair.guest.voice.hold = false }
        try pair.connect()
        try await pair.listen()
        let firstRound = try XCTUnwrap(pair.host.mic.active)
        try await pair.claim(hostLevel: 80, guestLevel: 40)
        try pair.host.mic.speak("Good evening", "Buenas noches")
        try pair.deliver()
        for _ in 0..<50 where pair.guest.voice.spoken.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(pair.guest.voice.spoken, ["Buenas noches"])
        XCTAssertEqual(pair.guest.voice.locale, AppLanguage.spanishSpain.locale)
        XCTAssertTrue(pair.host.voice.spoken.isEmpty)
        XCTAssertEqual(pair.guest.session.phase, .playback)
        XCTAssertNil(pair.host.mic.active)
        XCTAssertNil(pair.guest.mic.active)
        pair.guest.voice.hold = false
        for _ in 0..<100 where pair.guest.mic.active == nil {
            try await Task.sleep(for: .milliseconds(10))
            try pair.deliver()
        }
        XCTAssertNotEqual(firstRound, try XCTUnwrap(pair.guest.mic.active))
        XCTAssertEqual(pair.host.mic.active, pair.guest.mic.active)
    }

    func testGuestCannotInviteAndExpiryStopsBothPhones() async throws {
        let pair = Exchange()
        pair.guest.session.start(.host)
        XCTAssertEqual(pair.guest.link.attempts, 0)
        XCTAssertFalse(pair.guest.access.requestsPaywall)
        try pair.connect()
        try await pair.listen()
        pair.host.store.entitlement = ProEntitlement()
        try pair.deliver()
        XCTAssertEqual(pair.host.session.connection, .ended)
        XCTAssertEqual(pair.guest.session.connection, .ended)
        XCTAssertNil(pair.host.mic.active)
        XCTAssertNil(pair.guest.mic.active)
    }

    func testPauseAndRecoveryOnlyRetryThePendingTurnWithOriginalPartner() async throws {
        let pair = Exchange()
        pair.host.session.remember = true
        try pair.connect()
        XCTAssertEqual(pair.host.session.lastDevice, 2)
        try await pair.listen()
        try await pair.claim(hostLevel: 55, guestLevel: 70)
        try pair.guest.mic.speak("Sí", "Yes")
        let undelivered = try XCTUnwrap(pair.guest.session.pending)
        pair.guest.link.queue.removeAll()
        pair.host.link.lost?()
        pair.guest.link.lost?()
        XCTAssertEqual(pair.host.session.connection, .reconnecting)
        XCTAssertNil(pair.guest.mic.active)
        pair.guest.link.connected?(3, "Other")
        XCTAssertTrue(pair.guest.link.queue.isEmpty)
        pair.host.link.connected?(2, "Guest")
        pair.guest.link.connected?(1, "Host")
        try pair.deliver()
        XCTAssertEqual(pair.host.session.record?.turns.first?.id, undelivered.id)
        XCTAssertNil(pair.guest.session.pending)
        pair.host.link.received?(.turn(undelivered))
        XCTAssertEqual(pair.host.session.record?.turns.count, 1)
        XCTAssertEqual(pair.host.session.phase, .paused)
        try await pair.listen()
        pair.host.session.setForeground(false)
        try pair.deliver()
        XCTAssertEqual(pair.guest.session.phase, .paused)
        XCTAssertNil(pair.host.mic.active)
        XCTAssertEqual(pair.host.session.record?.turns.count, 1)
        pair.host.session.forget()
        XCTAssertNil(pair.host.session.lastDevice)
    }
}
