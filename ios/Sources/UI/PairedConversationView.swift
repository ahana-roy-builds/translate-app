import AVFoundation
@preconcurrency import MultipeerConnectivity
import SwiftUI

struct PairSetupView: View {
    @ObservedObject var pair: NearbyConversation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let partner = pair.remoteLanguage {
                    Section("Connected") {
                        LabeledContent("You", value: pair.language.nativeName)
                        LabeledContent("Partner", value: partner.nativeName)
                        Button("Disconnect", role: .destructive) {
                            pair.disconnect()
                            dismiss()
                        }
                        .accessibilityIdentifier("pair.disconnect")
                    }
                } else {
                    setup
                }
            }
            .navigationTitle("Pair Mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(pair.remoteLanguage == nil ? "Cancel" : "Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var setup: some View {
        Section("Your language") {
            Picker("Speak and hear", selection: $pair.language) {
                ForEach(AppLanguage.conversationLanguages) { language in
                    Text(language.nativeName).tag(language)
                }
            }
            .disabled(pair.isHosting || pair.isBrowsing || pair.peerName != nil)
        }

        Section("Nearby · Works offline") {
            if pair.peerName != nil {
                ProgressView("Confirming languages…")
            } else if pair.isHosting {
                if let code = pair.hostCode {
                    LabeledContent("Your pairing code", value: code)
                }
                Text("On the other iPhone, tap Find a partner and select the matching code.")
                if pair.invitationPending {
                    Text("Accept if your partner just selected your code.")
                    Button("Accept connection") { pair.respondToInvitation(accept: true) }
                    Button("Decline", role: .cancel) { pair.respondToInvitation(accept: false) }
                } else if pair.connecting {
                    ProgressView("Connecting…")
                }
                Button("Stop waiting") { pair.disconnect() }
            } else if pair.isBrowsing {
                if pair.connecting {
                    ProgressView("Waiting for your partner to accept…")
                } else {
                    Text(pair.nearby.isEmpty ? "Ask your partner to tap Wait for a partner." : "Select the code shown on your partner’s iPhone.")
                    ForEach(pair.nearby.sorted { $0.value < $1.value }, id: \.key) { peer, code in
                        Button("Pair with code \(code)") { pair.invite(peer) }
                    }
                }
                Button("Cancel search") { pair.disconnect() }
            } else {
                Text("No internet or shared Wi-Fi network needed. Keep both iPhones nearby with Wi-Fi and Bluetooth on. Download the language pair on both phones before going offline.")
                    .accessibilityIdentifier("pair.offline-instructions")
                Button("Wait for a partner", systemImage: "person.wave.2") { pair.host() }
                Button("Find a partner", systemImage: "magnifyingglass") { pair.browse() }
            }
            if let error = pair.error { Text(error).foregroundStyle(.secondary) }
        }

        if pair.peerName == nil, let url = ShareSpeakDuetView.appStoreURL {
            Section {
                ShareLink(item: url) { Label("Invite to install Speak Duet", systemImage: "square.and.arrow.up") }
            } footer: {
                Text("During beta, your partner needs a Speak Duet TestFlight invitation.")
            }
        }
    }
}

struct PairModeToolbarButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
        }
        .accessibilityLabel("Pair Mode")
        .accessibilityIdentifier("talk.pair-mode")
    }
}

struct PairedConversationView: View {
    @ObservedObject var pair: NearbyConversation
    let openPairMode: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(pair.language.nativeName)
                Image(systemName: "arrow.left.arrow.right")
                    .accessibilityHidden(true)
                Text(pair.remoteLanguage?.nativeName ?? "")
            }
            .font(.headline)
            .padding()

            ScrollViewReader { proxy in
                List {
                    if pair.turns.isEmpty {
                        Text("Original speech and translations will appear here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(pair.turns) { turn in
                        Section(turn.isIncoming ? "Partner" : "You") {
                            if let original = turn.original {
                                turnText("Original", original)
                            }
                            turnText("Translation", turn.translation)
                            if turn.isIncoming {
                                Button("Replay", systemImage: "speaker.wave.2") { pair.replay(turn) }
                                    .disabled(!pair.canReplay)
                            }
                        }
                        .id(turn.id)
                    }
                }
                .scrollContentBackground(.hidden)
                .onChange(of: pair.turns.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .bottom) }
                }
            }

            VStack(spacing: 8) {
                Text(pair.status).font(.subheadline)
                if let error = pair.error { Text(error).font(.footnote).foregroundStyle(.secondary) }

                Button(pair.isRecording ? "Stop and translate" : "Speak",
                       systemImage: pair.isRecording ? "stop.circle.fill" : "mic.fill") {
                    pair.toggleRecording()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!pair.canSpeak)

                if pair.canSpeak && !pair.isRecording {
                    Button("Pass turn") { pair.passTurn() }
                }
            }
            .padding()
        }
        .background(TranslatorTheme.canvas)
        .navigationTitle("Speak Duet")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                PairModeToolbarButton(action: openPairMode)
            }
        }
        .accessibilityIdentifier("talk.paired-side-by-side")
    }

    private func turnText(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled)
        }
    }
}

@MainActor
final class NearbyConversation: NSObject, ObservableObject, MCSessionDelegate,
    MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    static let service = "speak-duet"
    // JSON can represent each source byte as a six-byte escape.
    private static let maximumMessageBytes = 2 * 6 * TurnTextPolicy.maximumFinalUTF8Bytes + 1_024
    // The delegate hands off the reply to the main actor, where it is invoked once.
    private struct InvitationReply: @unchecked Sendable {
        let handler: (Bool, MCSession?) -> Void
    }

    private enum Message: Codable {
        case language(AppLanguage)
        case translation(String, AppLanguage, original: String?)
        case pass
    }

    struct Turn: Identifiable {
        let id = UUID()
        let original: String?
        let translation: String
        let isIncoming: Bool
    }

    @Published var language: AppLanguage
    @Published private(set) var remoteLanguage: AppLanguage?
    @Published private(set) var peerName: String?
    @Published private(set) var isHosting = false
    @Published private(set) var isBrowsing = false
    @Published private(set) var connecting = false
    @Published private(set) var invitationPending = false
    @Published private(set) var hostCode: String?
    @Published private(set) var nearby: [MCPeerID: String] = [:]
    @Published private(set) var isRecording = false
    @Published private(set) var turns: [Turn] = []
    @Published private(set) var error: String?
    @Published private var isMyTurn = false
    @Published private var isBusy = false

    private(set) var session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var invitation: ((Bool, MCSession?) -> Void)?
    private var pendingRemoteLanguage: AppLanguage?
    private var connectionTimeout: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var preview = false
    private var hasSentTranslation = false
    private let access: TranslationAccessManager
    private let audio = AudioCaptureService()
    private let speech = AppleSpeechRecognitionEngine()
    private let translation = AppleTranslationEngine()
    private let playback = PlaybackService(synthesis: AppleSpeechSynthesisEngine())

    init(language: AppLanguage, access: TranslationAccessManager) {
        self.language = language
        self.access = access
        session = Self.makeSession()
        super.init()
        session.delegate = self
        audio.onCaptureLimitReached = { [weak self] in self?.finishRecording() }
        audio.onCaptureInterrupted = { [weak self] in self?.cancelRecording("Recording was interrupted. Try again.") }
        audio.onCaptureFailed = { [weak self] message in self?.cancelRecording(message) }
    }

    #if DEBUG
    func installScreenshotFixture() {
        language = .englishUS
        peerName = "Screenshot partner"
        turns = [
            Turn(original: "Where is the train station?", translation: "¿Dónde está la estación de tren?", isIncoming: false),
            Turn(original: "Está a dos calles de aquí, a la izquierda.", translation: "It’s two blocks from here, on the left.", isIncoming: true),
        ]
        isMyTurn = true
        remoteLanguage = .spanishSpain
    }
    #endif

    private static func makeSession() -> MCSession {
        let name = String(UIDevice.current.name.prefix(30))
        return MCSession(peer: MCPeerID(displayName: name), securityIdentity: nil, encryptionPreference: .required)
    }

    var canSpeak: Bool {
        peerName != nil && remoteLanguage != nil && isMyTurn && !isBusy
    }

    var canReplay: Bool { canSpeak && !isRecording }

    var status: String {
        if remoteLanguage == nil { return "Confirming languages…" }
        if isRecording { return "Listening…" }
        if isBusy { return "Working on your conversation…" }
        return isMyTurn ? "Your turn" : "Waiting for your partner"
    }

    func host() {
        disconnect()
        isHosting = true
        let code = String(Int.random(in: 100_000...999_999))
        hostCode = code
        let advertiser = MCNearbyServiceAdvertiser(
            peer: session.myPeerID, discoveryInfo: ["code": code], serviceType: Self.service
        )
        self.advertiser = advertiser
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
    }

    func browse() {
        disconnect()
        isBrowsing = true
        let browser = MCNearbyServiceBrowser(peer: session.myPeerID, serviceType: Self.service)
        self.browser = browser
        browser.delegate = self
        browser.startBrowsingForPeers()
    }

    func invite(_ peer: MCPeerID) {
        guard let browser, let code = nearby[peer], !connecting else { return }
        error = nil
        connecting = true
        browser.invitePeer(peer, to: session, withContext: Data(code.utf8), timeout: 30)
        startConnectionTimeout()
    }

    func respondToInvitation(accept: Bool) {
        guard let invitation else { return }
        self.invitation = nil
        invitationPending = false
        connecting = accept
        invitation(accept, accept ? session : nil)
        if accept { startConnectionTimeout() }
        else { connectionTimeout?.cancel() }
    }

    private func startConnectionTimeout() {
        connectionTimeout?.cancel()
        connectionTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self else { return }
            if invitationPending {
                respondToInvitation(accept: false)
                error = "The invitation expired. Ask your partner to select your code again."
                return
            }
            guard connecting else { return }
            disconnect()
            error = "The connection timed out. Keep Pair Mode open on both iPhones and try again."
        }
    }

    func disconnect() {
        generation = UUID()
        task?.cancel()
        task = nil
        audio.cancel()
        speech.cancel()
        translation.cancel()
        playback.cancel()
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        connectionTimeout?.cancel()
        connectionTimeout = nil
        session.delegate = nil
        session.disconnect()
        session = Self.makeSession()
        session.delegate = self
        peerName = nil
        remoteLanguage = nil
        pendingRemoteLanguage = nil
        turns = []
        invitation?(false, nil)
        invitation = nil
        invitationPending = false
        connecting = false
        hostCode = nil
        nearby = [:]
        isHosting = false
        isBrowsing = false
        isRecording = false
        isMyTurn = false
        isBusy = false
        error = nil
        preview = false
        hasSentTranslation = false
    }

    func toggleRecording() {
        if isRecording { finishRecording() }
        else { startRecording() }
    }

    func replay(_ turn: Turn) {
        guard canReplay, turn.isIncoming else { return }
        play(turn.translation)
    }

    func passTurn() {
        guard canSpeak, !isRecording else { return }
        do {
            try send(.pass)
            isMyTurn = false
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func startRecording() {
        guard canSpeak, let target = remoteLanguage else { return }
        error = nil
        let startsPreview = !hasSentTranslation && access.beginConversationPreview()
        do {
            if !preview && !startsPreview { try access.authorizeTranslation() }
        } catch {
            self.error = error.localizedDescription
            return
        }
        preview = preview || startsPreview
        isBusy = true
        let source = language
        let operation = generation
        task = Task { [weak self] in
            guard let self else { return }
            do {
                guard await audio.requestPermission() else { throw PipelineError.permissionDenied }
                try Task.checkCancellation()
                try await speech.prepare(locale: source.locale)
                guard await translation.availability(source: source.language, target: target.language) == .ready else {
                    throw PipelineError.assetsUnavailable("Download this language pair in Language Packs before pairing.")
                }
                try Task.checkCancellation()
                try await speech.start(locale: source.locale) { _ in }
                try Task.checkCancellation()
                try audio.start { [speech] buffer in try speech.append(buffer) }
                isRecording = true
                isBusy = false
            } catch {
                guard generation == operation else { return }
                cancelRecording(error.localizedDescription)
            }
        }
    }

    private func finishRecording() {
        guard isRecording, let target = remoteLanguage else { return }
        isRecording = false
        isBusy = true
        let source = language
        let operation = generation
        task = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await audio.stop()
                let transcript = try await speech.finish()
                let text = try TurnTextPolicy.validatedFinal(transcript.text, field: "speech")
                let output = try await translation.translate(text, source: source.language, target: target.language)
                let validated = try TurnTextPolicy.validatedFinal(output, field: "translation")
                try Task.checkCancellation()
                try send(.translation(validated, target, original: text))
                turns.append(Turn(original: text, translation: validated, isIncoming: false))
                if preview && !hasSentTranslation { access.recordConversationPreviewUse() }
                hasSentTranslation = true
                isMyTurn = false
                isBusy = false
            } catch {
                guard generation == operation else { return }
                cancelRecording(error.localizedDescription)
            }
        }
    }

    private func cancelRecording(_ message: String) {
        task?.cancel()
        audio.cancel()
        speech.cancel()
        translation.cancel()
        isRecording = false
        isBusy = false
        error = message
    }

    private func play(_ text: String) {
        isBusy = true
        let operation = generation
        task = Task { [weak self] in
            guard let self else { return }
            defer { if generation == operation { isBusy = false } }
            do {
                try playback.prepare(locale: language.locale)
                try await playback.speak(text, locale: language.locale, slower: false)
            } catch {
                if generation == operation { self.error = error.localizedDescription }
            }
        }
    }

    private func connected(name: String) {
        guard peerName == nil else { return }
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        peerName = name
        isMyTurn = isHosting
        isHosting = false
        isBrowsing = false
        nearby = [:]
        do {
            try send(.language(language))
            if let target = pendingRemoteLanguage { completePairing(with: target) }
        } catch {
            disconnect()
            self.error = "Could not exchange languages. Pair again."
        }
    }

    private func completePairing(with target: AppLanguage) {
        connectionTimeout?.cancel()
        connectionTimeout = nil
        connecting = false
        pendingRemoteLanguage = nil
        remoteLanguage = target
    }

    private func send(_ message: Message) throws {
        let peers = session.connectedPeers
        guard peers.count == 1 else { throw PipelineError.server("Pair with one nearby iPhone.") }
        try session.send(JSONEncoder().encode(message), toPeers: peers, with: .reliable)
    }

    private func receive(_ data: Data) {
        guard data.count <= Self.maximumMessageBytes, let message = try? JSONDecoder().decode(Message.self, from: data) else { return }
        switch message {
        case .language(let target):
            guard remoteLanguage == nil else { return }
            guard AppLanguage.conversationLanguages.contains(target), target != language else {
                disconnect()
                error = "Choose two different supported languages and pair again."
                return
            }
            if peerName == nil {
                pendingRemoteLanguage = target
            } else {
                completePairing(with: target)
            }
        case .translation(let text, let target, let original):
            guard target == language, remoteLanguage != nil, !isMyTurn, !isBusy, !isRecording,
                  let validated = try? TurnTextPolicy.validatedFinal(text, field: "translation") else { return }
            let source = original.flatMap { try? TurnTextPolicy.validatedFinal($0, field: "speech") }
            turns.append(Turn(original: source, translation: validated, isIncoming: true))
            isMyTurn = true
            play(validated)
        case .pass:
            guard remoteLanguage != nil, !isMyTurn else { return }
            isMyTurn = true
        }
    }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let advertiserID = ObjectIdentifier(advertiser)
        let code = context.flatMap { String(data: $0, encoding: .utf8) }
        let reply = InvitationReply(handler: invitationHandler)
        Task { @MainActor [weak self] in
            guard let self, self.advertiser.map(ObjectIdentifier.init) == advertiserID,
                  let code, code == hostCode, !connecting, invitation == nil else {
                reply.handler(false, nil)
                return
            }
            invitation = reply.handler
            invitationPending = true
            startConnectionTimeout()
        }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        discoveryFailed(id: ObjectIdentifier(advertiser))
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let browserID = ObjectIdentifier(browser)
        guard let code = info?["code"], code.utf8.count == 6,
              code.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
        Task { @MainActor [weak self] in
            guard let self, self.browser.map(ObjectIdentifier.init) == browserID else { return }
            nearby[peerID] = code
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let browserID = ObjectIdentifier(browser)
        Task { @MainActor [weak self] in
            guard let self, self.browser.map(ObjectIdentifier.init) == browserID else { return }
            nearby.removeValue(forKey: peerID)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        discoveryFailed(id: ObjectIdentifier(browser))
    }

    private nonisolated func discoveryFailed(id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, advertiser.map(ObjectIdentifier.init) == id || browser.map(ObjectIdentifier.init) == id else { return }
            disconnect()
            error = "Nearby discovery couldn’t start. Turn on Wi-Fi and Bluetooth on both iPhones and allow Local Network access for Speak Duet in Settings."
        }
    }

    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let sessionID = ObjectIdentifier(session)
        let name = peerID.displayName
        Task { @MainActor [weak self] in
            guard let self, ObjectIdentifier(self.session) == sessionID else { return }
            if state == .connected {
                if self.session.connectedPeers.count > 1 {
                    disconnect()
                    error = "Pair with one partner at a time."
                } else {
                    connected(name: name)
                }
            } else if state == .notConnected, peerName != nil || connecting {
                let wasConnected = peerName != nil
                disconnect()
                error = wasConnected ? "Your partner disconnected." : "The connection was declined or couldn’t be established. Try again."
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        let sessionID = ObjectIdentifier(session)
        Task { @MainActor [weak self] in
            guard let self, ObjectIdentifier(self.session) == sessionID else { return }
            receive(data)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
