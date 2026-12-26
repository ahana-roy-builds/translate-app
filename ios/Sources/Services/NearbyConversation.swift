import AVFoundation
import Combine
import Foundation
import WiFiAware

@MainActor
final class NearbyConversation: ObservableObject {
    enum Connection: Equatable {
        case idle, inviting, joining, confirming, connected, reconnecting, offline, ended
    }

    enum Phase: Equatable {
        case paused, waiting, preparing, listening, speaking, translating, partnerSpeaking, sending, playback
    }

    @Published var language: AppLanguage
    @Published var remember = false
    @Published private(set) var connection = Connection.idle
    @Published private(set) var partnerName = ""
    @Published private(set) var remoteLanguage: AppLanguage?
    @Published private(set) var phase = Phase.paused
    @Published private(set) var record: ConversationRecord?
    @Published private(set) var draft: String?
    @Published private(set) var error: String?
    @Published private(set) var partnerReady = false
    @Published private(set) var pending: PhoneTurn?
    @Published private(set) var role = PhoneRole.host
    @Published private(set) var lastDevice: UInt64?
    @Published private(set) var lastName: String?
    @Published private(set) var lastRole: PhoneRole?

    private var session: UUID?
    private var device: UInt64?
    private var foreground = true
    private var attempt = 0
    private var timeout: Task<Void, Never>?
    private var recovery: Task<Void, Never>?
    private var permission: Task<Void, Never>?
    private var speechTask: Task<Void, Never>?
    private var talk: TalkAnalyticsSession?
    private var hostObservation: AnyCancellable?
    private var previousRound: UUID?
    private var round: UUID?
    private var granted: PhoneRole?
    private var localStrength: UInt8?
    private var guestStrength: UInt8?
    private var arbitration: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var endpoint: ContinuousClock.Instant?
    private var wantsListening = false
    private var replaying = false
    private let link: any PhoneLink
    private let microphone: any PhoneListening
    private let playback: PlaybackService
    private let settings: SettingsStore
    private let access: TranslationAccessManager
    private let history: HistoryStore
    private let analytics: ProductAnalytics
    private let defaults: UserDefaults
    private static let rememberedKey = "SpeakDuet.RememberedPhone"

    init(settings: SettingsStore, access: TranslationAccessManager, history: HistoryStore,
         analytics: ProductAnalytics, link: any PhoneLink = NearbyPhoneLink(),
         microphone: any PhoneListening = PhoneMicrophone(),
         playback: PlaybackService = PlaybackService(synthesis: AppleSpeechSynthesisEngine()),
         defaults: UserDefaults = .standard) {
        self.settings = settings
        self.access = access
        self.history = history
        self.analytics = analytics
        self.link = link
        self.microphone = microphone
        self.playback = playback
        self.defaults = defaults
        language = settings.value.defaultLanguage
        if let saved = defaults.dictionary(forKey: Self.rememberedKey) as? [String: String] {
            lastDevice = saved["id"].flatMap(UInt64.init)
            lastName = saved["name"]
            lastRole = saved["role"].flatMap(PhoneRole.init)
        }
        link.connected = { [weak self] id, name in self?.connected(id, name: name) }
        link.received = { [weak self] in self?.receive($0) }
        link.lost = { [weak self] in self?.lostConnection() }
        hostObservation = access.$state.removeDuplicates().sink { [weak self] state in
            guard let self, role == .host, !state.allowsTranslation,
                  connection != .idle, connection != .ended else { return }
            stopHosting(state.message)
        }
    }

    var active: Bool { session != nil }
    var continuing: Bool { !active && record != nil }
    var isRunning: Bool { wantsListening || (phase != .paused && !replaying) }
    var pair: LanguagePair? { remoteLanguage.map { LanguagePair(traveler: language, local: $0) } }

    func configure(saved: ConversationRecord? = nil) {
        guard !active else { return }
        resetSetup()
        record = saved
        language = saved?.languagePair?.traveler ?? settings.value.defaultLanguage
        remember = false
        analytics.record(.connectOpened)
    }

    func forget() {
        defaults.removeObject(forKey: Self.rememberedKey)
        lastDevice = nil
        lastName = nil
        lastRole = nil
        remember = false
    }

    func resetSetup() {
        guard !active else { return }
        timeout?.cancel()
        recovery?.cancel()
        link.close()
        connection = .idle
        remoteLanguage = nil
        partnerName = ""
        device = nil
        error = nil
    }

    func start(_ requested: PhoneRole, device selected: UInt64? = nil) {
        guard beginSetup(requested, device: selected) else { return }
        link.start(role: requested, device: selected)
    }

    func join(_ endpoint: WAEndpoint) {
        guard beginSetup(.guest, device: endpoint.device.id) else { return }
        link.join(endpoint)
    }

    private func beginSetup(_ requested: PhoneRole, device selected: UInt64?) -> Bool {
        guard foreground, !active, connection == .idle else { return false }
        if requested == .host {
            access.refresh()
            guard access.state.allowsTranslation else {
                error = access.state.message
                return false
            }
        } else if selected == nil { return false }
        role = requested
        error = nil
        device = selected
        connection = requested == .host ? .inviting : .joining
        scheduleTimeout(seconds: requested == .host ? 90 : 20)
        return true
    }

    private func scheduleTimeout(seconds: Int) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.lostConnection()
        }
    }

    private func connected(_ id: UInt64, name: String) {
        guard [.inviting, .joining, .reconnecting].contains(connection) else { return }
        guard device == nil || device == id else { lostConnection(); return }
        device = id
        partnerName = name
        scheduleTimeout(seconds: 45)
        link.send(.hello(role: role, language: language, session: session))
    }

    private func checkAccess() -> Bool {
        if role == .guest { return connection == .connected }
        access.refresh()
        return access.state.allowsTranslation
    }

    private func stopHosting(_ message: String) {
        link.send(.end)
        if active { partnerEnded() } else { resetSetup() }
        error = message
    }

    func accept() {
        guard role == .host, connection == .confirming, checkAccess() else { return }
        let id = UUID()
        link.send(.accepted(id))
        enterSession(id)
    }

    private func hello(_ other: PhoneRole, language target: AppLanguage, session proposed: UUID?) {
        guard other != role, session == proposed, device != nil,
              [.inviting, .joining, .reconnecting].contains(connection) else { lostConnection(); return }
        let languages = LanguagePair(traveler: language, local: target)
        guard LocalConversationLanguagePolicy.supports(languages),
              record == nil || record?.languagePair == languages else {
            stopHosting(continuing ? "Choose the same languages as the saved conversation." :
                            "Choose two different supported languages. Hindi pairs with English.")
            return
        }
        remoteLanguage = target
        if role == .host {
            if let session, checkAccess() {
                link.send(.accepted(session))
                enterSession(session)
            } else if !active { connection = .confirming }
        }
    }

    private func enterSession(_ id: UUID) {
        guard let pair, let device else { return }
        timeout?.cancel()
        recovery?.cancel()
        attempt = 0
        if active {
            analytics.record(.partnerReconnected)
        } else {
            let saved = record != nil
            if record == nil {
                let now = Date()
                record = ConversationRecord(id: UUID(), createdAt: now, updatedAt: now,
                    languageA: language.code, languageB: pair.local.code,
                    title: "\(language.displayName) – \(pair.local.displayName)", turns: [], pairedConversation: true)
            }
            if let record {
                talk = TalkAnalyticsSession.open(record, origin: saved ? .history : .new, recorder: analytics)
            }
            if remember {
                lastDevice = device
                lastName = partnerName
                lastRole = role
                defaults.set(["id": String(device), "name": partnerName, "role": role.rawValue], forKey: Self.rememberedKey)
            }
            analytics.record(.partnerConnected, layout: .connectedPhones)
        }
        session = id
        connection = .connected
        error = nil
        // At most one finalized turn can be in flight. Replay it only to the same live session.
        if let pending {
            link.send(.turn(pending))
            scheduleTimeout(seconds: 12)
        }
    }

    private func receive(_ message: PhoneMessage) {
        switch message {
        case let .hello(other, language, session):
            hello(other, language: language, session: session)
        case .accepted(let id):
            guard role == .guest, remoteLanguage != nil,
                  connection == .joining || (connection == .reconnecting && session == id) else { return }
            enterSession(id)
        case .end:
            if active { partnerEnded() }
            else { resetSetup(); error = "Your partner closed the invitation." }
        default:
            guard connection == .connected, checkAccess() else { return }
            handleTurnMessage(message)
        }
    }

    private func handleTurnMessage(_ message: PhoneMessage) {
        switch message {
        case .ready:
            partnerReady = true
            beginIfReady()
        case .listen(let id):
            guard role == .guest, wantsListening, partnerReady, round == nil else { return }
            listen(id)
        case let .claim(id, strength):
            guard role == .host, id == round, granted == nil, guestStrength == nil else { return }
            guestStrength = strength
            arbitrate()
        case let .grant(id, speaker):
            guard role == .guest, id == round, granted == nil else { return }
            assign(speaker)
        case .turn(let turn):
            receiveTurn(turn)
        case .received(let id):
            if pending?.id == id {
                timeout?.cancel()
                pending = nil
            }
        case .finished(let id):
            guard round == id, granted == role else { return }
            completeRound()
        case .pause:
            pause(notify: false, reason: .talkUserPause)
        default: break
        }
    }

    func resume() {
        guard foreground, connection == .connected, phase == .paused, !wantsListening,
              pending == nil, checkAccess(), hasRoom else { return }
        error = nil
        phase = .preparing
        permission = Task { [weak self] in
            guard let self else { return }
            let allowed = await microphone.requestPermission()
            guard !Task.isCancelled, connection == .connected, foreground else { return }
            guard allowed else {
                pause()
                error = "Allow microphone access in Settings to speak."
                return
            }
            wantsListening = true
            phase = .waiting
            link.send(.ready)
            beginIfReady()
        }
    }

    private var hasRoom: Bool {
        guard (record?.turns.last?.sequence ?? -1) + 1 < ConversationContentPolicy.maximumTurns else {
            pause()
            error = "This conversation is full. Start a new conversation."
            return false
        }
        return true
    }

    private func beginIfReady() {
        guard role == .host, wantsListening, partnerReady, round == nil, checkAccess(), hasRoom else { return }
        let id = UUID()
        link.send(.listen(id))
        listen(id)
    }

    private func listen(_ id: UUID) {
        guard let pair, hasRoom else { return }
        round = id
        phase = .preparing
        watchRound(seconds: 30)
        microphone.listen(for: id, pair: pair, strategy: settings.value.continuousTranslationStrategy) { [weak self] event in
            guard let self, self.round == id, self.granted != self.role.partner else { return }
            self.handleAudio(event)
        }
    }

    private func watchRound(seconds: TimeInterval, silence: Bool = false) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self, self.round != nil else { return }
            if silence {
                pause(reason: .talkSilencePause)
                error = "Paused after 20 seconds of silence."
            } else {
                lostConnection()
            }
        }
    }

    private func handleAudio(_ event: PhoneListeningEvent) {
        guard let round else { return }
        switch event {
        case .listening:
            phase = .listening
            talk?.listening(layout: .connectedPhones)
            if role == .host { watchRound(seconds: ContinuousModePolicy.silenceTimeout, silence: true) }
        case .speech(let strength):
            guard localStrength == nil else { return }
            localStrength = strength
            phase = .speaking
            if role == .guest { link.send(.claim(round, strength: strength)) }
            else { arbitrate() }
        case .draft(let text):
            if localStrength != nil { draft = text }
        case .translating:
            phase = .translating
            endpoint = .now
        case .result(let turn):
            guard granted == role, turn.id == round, pending == nil, checkAccess() else { return }
            microphone.stop()
            draft = nil
            guard append(turn, speaker: .traveler) else { return }
            phase = .sending
            pending = turn
            link.send(.turn(turn))
            watchRound(seconds: 90)
        case .interrupted(let message):
            pause(reason: .talkInterruption)
            error = message
        }
    }

    /// One arbiter prevents two nearby microphones from submitting the same sentence.
    /// Compare the short onset levels, resolving ties in favor of the first claim.
    private func arbitrate() {
        guard arbitration == nil else { return }
        let first: PhoneRole = localStrength == nil ? .guest : .host
        arbitration = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            guard let self, let round, granted == nil, checkAccess() else { return }
            let winner: PhoneRole
            if let localStrength, let guestStrength, localStrength != guestStrength {
                winner = localStrength > guestStrength ? .host : .guest
            } else {
                winner = first
            }
            link.send(.grant(round, winner))
            assign(winner)
        }
    }

    private func assign(_ speaker: PhoneRole) {
        granted = speaker
        watchRound(seconds: 50)
        if speaker == role {
            microphone.grant()
        } else {
            microphone.stop()
            draft = nil
            phase = .partnerSpeaking
        }
    }

    private func receiveTurn(_ turn: PhoneTurn) {
        if record?.turns.contains(where: { $0.id == turn.id }) == true {
            link.send(.received(turn.id))
            return
        }
        guard (turn.id == round && granted == role.partner) || turn.id == previousRound else { return }
        guard append(turn, speaker: .local) else { return }
        link.send(.received(turn.id))
        guard turn.id == round else { return }
        if settings.value.autoSpeak { play(turn.translation, replay: false) }
        else { finishReceiving() }
    }

    private func append(_ turn: PhoneTurn, speaker: SpeakerSide) -> Bool {
        guard let pair, var record, hasRoom,
              let original = try? TurnTextPolicy.validatedFinal(turn.original, field: "speech"),
              let translation = try? TurnTextPolicy.validatedFinal(turn.translation, field: "translation") else {
            pause()
            return false
        }
        let now = max(record.updatedAt, Date())
        let item = ConversationTurn(id: turn.id, sequence: (record.turns.last?.sequence ?? -1) + 1,
            speaker: speaker, sourceLocale: pair.source(for: speaker).code,
            targetLocale: pair.target(for: speaker).code, sourceText: original, translatedText: translation,
            userEdited: false, createdAt: now, entities: [], route: .local, recognitionConfidence: nil)
        record.turns.append(item)
        record.updatedAt = now
        talk?.committed(item.id, speaker: speaker, layout: .connectedPhones, endpoint: endpoint)
        record.talkMilestones = talk?.milestones
        self.record = record
        if settings.value.saveHistoryOnDevice { history.saveTurn(item, in: record) }
        return true
    }

    func replay(_ item: ConversationTurn) {
        guard item.speaker == .local, !replaying, connection != .reconnecting else { return }
        if isRunning { pause() }
        talk?.replayed(layout: .connectedPhones)
        play(item.translatedText, replay: true)
    }

    private func play(_ text: String, replay: Bool) {
        replaying = replay
        phase = .playback
        watchRound(seconds: 90)
        speechTask = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                try playback.prepare(locale: language.locale)
                try await playback.speak(text, locale: language.locale, slower: settings.value.slowerSpeech)
                try await Task.sleep(for: .milliseconds(220))
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            if replay { replaying = false; phase = .paused }
            else { finishReceiving() }
        }
    }

    private func finishReceiving() {
        guard let round else { return }
        link.send(.finished(round))
        completeRound()
    }

    private func clearRound() {
        arbitration?.cancel()
        arbitration = nil
        watchdog?.cancel()
        microphone.stop()
        if let round { previousRound = round }
        round = nil
        granted = nil
        draft = nil
        localStrength = nil
        guestStrength = nil
        endpoint = nil
    }

    private func completeRound() {
        clearRound()
        phase = .waiting
        beginIfReady()
    }

    func pause(notify: Bool = true, reason: UsageOutcome = .talkUserPause) {
        if notify && connection == .connected { link.send(.pause) }
        if wantsListening { talk?.paused(reason, layout: .connectedPhones) }
        permission?.cancel()
        speechTask?.cancel()
        playback.cancel()
        clearRound()
        replaying = false
        phase = .paused
        wantsListening = false
        partnerReady = false
    }

    func setForeground(_ active: Bool) {
        foreground = active
        if !active {
            if self.active { pause(reason: .talkInterruption) }
            else { resetSetup() }
            recovery?.cancel()
        } else if connection == .reconnecting {
            reconnect()
        }
    }

    private func lostConnection() {
        link.close()
        timeout?.cancel()
        guard active else {
            resetSetup()
            error = "Couldn’t connect. Keep both iPhones nearby with Wi-Fi on and try again."
            return
        }
        guard connection != .ended else { return }
        if connection == .connected { analytics.record(.connectionInterrupted) }
        pause(notify: false, reason: .talkInterruption)
        connection = .reconnecting
        if foreground { reconnect() }
    }

    func reconnect() {
        guard active, let device, connection == .offline || connection == .reconnecting else { return }
        if connection == .offline { attempt = 0 }
        guard attempt < 3 else { connection = .offline; return }
        attempt += 1
        connection = .reconnecting
        recovery?.cancel()
        recovery = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, foreground, connection == .reconnecting else { return }
            link.start(role: role, device: device)
            scheduleTimeout(seconds: 12)
        }
    }

    private func partnerEnded() {
        pause(notify: false)
        timeout?.cancel()
        recovery?.cancel()
        link.close()
        connection = .ended
    }

    func disconnect() {
        if connection == .connected || connection == .confirming { link.send(.end) }
        if active { analytics.record(.connectionEnded) }
        partnerEnded()
        pending = nil
        previousRound = nil
        session = nil
        talk = nil
        record = nil
        resetSetup()
    }

    #if DEBUG && targetEnvironment(simulator)
    func selectSimulatedPartner() {
        _ = beginSetup(.guest, device: 1)
    }

    func installScreenshotFixture() {
        role = .guest
        language = .englishUS
        remoteLanguage = .spanishSpain
        partnerName = "Nearby iPhone"
        device = 1
        enterSession(UUID())
        _ = append(PhoneTurn(id: UUID(), original: "Where is the train station?", translation: "¿Dónde está la estación de tren?"), speaker: .traveler)
        _ = append(PhoneTurn(id: UUID(), original: "Está a dos calles de aquí, a la izquierda.", translation: "It’s two blocks from here, on the left."), speaker: .local)
    }
    #endif
}
