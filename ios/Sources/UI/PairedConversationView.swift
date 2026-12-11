import AVFoundation
@preconcurrency import MultipeerConnectivity
import SwiftUI

struct PairedConversationView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var pair: NearbyConversation
    @State private var browsing = false

    init(language: AppLanguage, access: TranslationAccessManager) {
        _pair = StateObject(wrappedValue: NearbyConversation(language: language, access: access))
    }

    var body: some View {
        List {
            Section("Your language") {
                Picker("Speak and hear", selection: $pair.language) {
                    ForEach(AppLanguage.conversationLanguages) { language in
                        Text(language.nativeName).tag(language)
                    }
                }
                .disabled(pair.isHosting || browsing || pair.peerName != nil)
            }
            Section("Nearby conversation") {
                if let name = pair.peerName {
                    LabeledContent("Connected to", value: name)
                    if let language = pair.remoteLanguage {
                        LabeledContent("Partner speaks and hears", value: language.nativeName)
                    }
                    Text(pair.status)
                    Button(pair.isRecording ? "Stop and translate" : "Speak", systemImage: pair.isRecording ? "stop.circle" : "mic") {
                        pair.toggleRecording()
                    }
                    .disabled(!pair.canSpeak)
                    if pair.canSpeak && !pair.isRecording {
                        Button("Pass turn") { pair.passTurn() }
                    }
                    Button("Disconnect", role: .destructive) { pair.disconnect() }
                } else if pair.isHosting {
                    Text("Ask your partner to open Pair Mode and tap Find a partner. Accept their invitation on this iPhone.")
                    Button("Stop waiting") { pair.disconnect() }
                } else {
                    Text("Prepare the language pair on both iPhones first. Pair Mode sends translated text to your partner. Audio plays through each iPhone’s current output.")
                    Button("Wait for a partner", systemImage: "person.wave.2") { pair.host() }
                    Button("Find a partner", systemImage: "magnifyingglass") {
                        pair.prepareToBrowse()
                        browsing = true
                    }
                }
                if let error = pair.error { Text(error).foregroundStyle(.secondary) }
            }

            if let text = pair.receivedText {
                Section("Translation for you") {
                    Text(text)
                    Button("Replay", systemImage: "speaker.wave.2") { pair.replay() }
                        .disabled(!pair.canReplay)
                }
            }

            if pair.peerName == nil, let url = ShareSpeakDuetView.appStoreURL {
                Section {
                    ShareLink(item: url) { Label("Invite to install Speak Duet", systemImage: "square.and.arrow.up") }
                } footer: {
                    Text("Share the App Store link. During beta, your partner needs an invitation to Speak Duet in TestFlight.")
                }
            }
        }
        .navigationTitle("Pair Mode")
        .sheet(isPresented: $browsing, onDismiss: pair.browserDismissed) {
            NearbyPartnerBrowser(session: pair.session) {
                browsing = false
            }
        }
        .onDisappear { pair.disconnect() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                browsing = false
                pair.disconnect()
            }
        }
    }
}

private struct NearbyPartnerBrowser: UIViewControllerRepresentable {
    let session: MCSession
    let dismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> MCBrowserViewController {
        let controller = MCBrowserViewController(serviceType: NearbyConversation.service, session: session)
        controller.maximumNumberOfPeers = 2
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MCBrowserViewController, context: Context) {}

    final class Coordinator: NSObject, MCBrowserViewControllerDelegate {
        let dismiss: () -> Void

        init(dismiss: @escaping () -> Void) { self.dismiss = dismiss }
        func browserViewControllerDidFinish(_ browserViewController: MCBrowserViewController) { dismiss() }
        func browserViewControllerWasCancelled(_ browserViewController: MCBrowserViewController) { dismiss() }
    }
}

@MainActor
private final class NearbyConversation: NSObject, ObservableObject, MCSessionDelegate {
    static let service = "speak-duet"
    private enum Message: Codable {
        case language(AppLanguage)
        case translation(String, AppLanguage)
        case pass
    }

    @Published var language: AppLanguage
    @Published private(set) var remoteLanguage: AppLanguage?
    @Published private(set) var peerName: String?
    @Published private(set) var isHosting = false
    @Published private(set) var isRecording = false
    @Published private(set) var receivedText: String?
    @Published private(set) var error: String?
    @Published private var isMyTurn = false
    @Published private var isBusy = false

    private(set) var session: MCSession
    private var advertiser: MCAdvertiserAssistant?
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
        let assistant = MCAdvertiserAssistant(serviceType: Self.service, discoveryInfo: nil, session: session)
        advertiser = assistant
        assistant.start()
    }

    func prepareToBrowse() { disconnect() }

    func browserDismissed() {
        if let peer = session.connectedPeers.first {
            connected(name: peer.displayName)
        } else {
            disconnect()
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
        advertiser?.stop()
        advertiser = nil
        session.delegate = nil
        session.disconnect()
        session = Self.makeSession()
        session.delegate = self
        peerName = nil
        remoteLanguage = nil
        receivedText = nil
        isHosting = false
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

    func replay() {
        guard canReplay, let receivedText else { return }
        play(receivedText)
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
                try send(.translation(validated, target))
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
        advertiser?.stop()
        advertiser = nil
        peerName = name
        isMyTurn = isHosting
        isHosting = false
        do { try send(.language(language)) }
        catch { disconnect(); self.error = "Could not exchange languages. Pair again." }
    }

    private func send(_ message: Message) throws {
        let peers = session.connectedPeers
        guard peers.count == 1 else { throw PipelineError.server("Pair with one nearby iPhone.") }
        try session.send(JSONEncoder().encode(message), toPeers: peers, with: .reliable)
    }

    private func receive(_ data: Data) {
        guard data.count <= 32_768, let message = try? JSONDecoder().decode(Message.self, from: data) else { return }
        switch message {
        case .language(let target):
            guard remoteLanguage == nil else { return }
            guard AppLanguage.conversationLanguages.contains(target), target != language else {
                disconnect()
                error = "Choose two different supported languages and pair again."
                return
            }
            remoteLanguage = target
        case .translation(let text, let target):
            guard target == language, remoteLanguage != nil, !isMyTurn, !isBusy, !isRecording,
                  let validated = try? TurnTextPolicy.validatedFinal(text, field: "translation") else { return }
            receivedText = validated
            isMyTurn = true
            play(validated)
        case .pass:
            guard remoteLanguage != nil, !isMyTurn else { return }
            isMyTurn = true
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
            } else if state == .notConnected, peerName != nil {
                disconnect()
                error = "Your partner disconnected."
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
