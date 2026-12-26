import AVFoundation
import DeviceDiscoveryUI
import Network
import SwiftUI
import WiFiAware

struct PairModeToolbarButton: View {
    let action: () -> Void
    var body: some View {
        Button("Connect Phones", systemImage: "iphone.gen3.radiowaves.left.and.right", action: action)
            .labelStyle(.iconOnly)
            .accessibilityIdentifier("talk.pair-mode")
    }
}

struct PairSetupView: View {
    @ObservedObject var pair: NearbyConversation
    @ObservedObject var access: TranslationAccessManager
    @ObservedObject var subscription: SubscriptionManager
    let dismiss: () -> Void
    @State private var showPlans = false
    #if DEBUG && targetEnvironment(simulator)
    @State private var showSimulatedPicker = false
    #endif

    private var fixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.pairedScreenshot")
        #else
        false
        #endif
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                        .font(.system(size: 42, weight: .medium))
                        .foregroundStyle(TranslatorTheme.accent)
                        .padding(18)
                        .background(TranslatorTheme.softAccent, in: Circle())
                        .accessibilityHidden(true)
                    if pair.active {
                        Text(pair.partnerName).font(.title2.bold())
                        if let languages = pair.pair {
                            Text("\(languages.traveler.nativeName)  ↔  \(languages.local.nativeName)")
                        }
                        Button("Disconnect", role: .destructive) { pair.disconnect(); dismiss() }
                            .accessibilityIdentifier("pair.disconnect")
                    } else {
                        setup
                    }
                    if let error = pair.error {
                        Text(error).font(.subheadline).foregroundStyle(TranslatorTheme.stop)
                    }
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(TranslatorTheme.canvas)
            .navigationTitle("Connect Phones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(pair.active ? "Done" : "Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showPlans) {
                SpeakDuetSubscriptionView(subscription: subscription, access: access)
            }
        }
        .tint(TranslatorTheme.accent)
        #if DEBUG && targetEnvironment(simulator)
        .sheet(isPresented: $showSimulatedPicker) {
            Button("Select nearby iPhone") {
                pair.selectSimulatedPartner()
                showSimulatedPicker = false
            }
        }
        #endif
        .countedScreen(.connectPhones)
    }

    @ViewBuilder private var setup: some View {
        switch pair.connection {
        case .idle:
            Text("Speak in your language and hear translations on your own iPhone.")
                .font(.title3.weight(.semibold))
            VStack(spacing: 12) {
                HStack {
                    Text("I speak").fontWeight(.medium)
                    Spacer()
                    Picker("I speak", selection: $pair.language) {
                        ForEach(AppLanguage.conversationLanguages) { Text($0.nativeName).tag($0) }
                    }
                    .labelsHidden()
                    .disabled(pair.continuing)
                }
                Divider()
                Toggle("Remember this partner", isOn: $pair.remember)
                    .tint(TranslatorTheme.accent)
                    .accessibilityIdentifier("pair.remember")
            }
            .padding().relayCard()
            if pair.continuing, let saved = pair.record?.languagePair {
                Text("Reconnect with a \(saved.local.displayName) speaker. Only new turns will be shared.")
                    .font(.subheadline)
            }
            if let name = pair.lastName, let device = pair.lastDevice, let role = pair.lastRole {
                HStack {
                    Button("Reconnect with \(name)") { start(role, device: device) }
                    Spacer()
                    Button("Forget", role: .destructive) { pair.forget() }
                }
                .font(.subheadline)
            }
            VStack(spacing: 12) {
                Button { start(.host) } label: {
                    Label("Invite a partner", systemImage: "person.badge.plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("pair.invite")
                .disabled(!NearbyPhoneLink.available && !fixture)
                if NearbyPhoneLink.available, let service = WASubscribableService.allServices[NearbyPhoneLink.service] {
                    DevicePicker(.wifiAware(.connecting(to: .userSpecifiedDevices, from: service)),
                                 access: pair.remember ? .permanent : .default) { endpoint in
                        pair.join(endpoint)
                    } label: {
                        joinLabel
                    } fallback: {
                        unavailable
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        #if DEBUG && targetEnvironment(simulator)
                        if fixture {
                            if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.pickerDismissal") {
                                showSimulatedPicker = true
                            } else {
                                pair.installScreenshotFixture()
                            }
                        }
                        #endif
                    } label: { joinLabel }
                    .buttonStyle(.bordered).disabled(!fixture)
                    if !fixture { unavailable }
                }
            }
            .controlSize(.large)
            Text("Only the person inviting needs Pro. Both phones need Speak Duet, Wi-Fi on and the languages downloaded for offline use.")
                .accessibilityIdentifier("pair.offline-instructions")
                .font(.footnote).foregroundStyle(TranslatorTheme.muted)
            Label("Both phones receive the original text and translation. Each person can save a copy. Audio stays on your phone.",
                  systemImage: "lock.fill")
                .font(.footnote).foregroundStyle(TranslatorTheme.muted)
            if let url = ShareSpeakDuetView.appStoreURL {
                ShareLink(item: url) { Label("Share Speak Duet", systemImage: "square.and.arrow.up") }
            }
        case .inviting:
            Text("Invite a partner").font(.title2.bold())
            Text("Ask your partner to tap Join a conversation. For a new phone, open pairing below and confirm the PIN together.")
            if NearbyPhoneLink.available, let service = WAPublishableService.allServices[NearbyPhoneLink.service] {
                DevicePairingView(.wifiAware(.connecting(to: service, from: .userSpecifiedDevices)),
                                  access: pair.remember ? .permanent : .default) {
                    Label("Pair a new iPhone", systemImage: "iphone.gen3")
                } fallback: {
                    unavailable
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
            ProgressView("Waiting for your partner…")
            Button("Back") { pair.resetSetup() }
        case .joining:
            ProgressView(pair.remoteLanguage == nil ? "Connecting to your partner…" : "Waiting for your partner to accept…")
                .accessibilityIdentifier("pair.connecting")
            Button("Back") { pair.resetSetup() }
        case .confirming:
            Text("Connect with \(pair.partnerName)?").font(.title2.bold())
            Text("\(pair.language.nativeName)  ↔  \(pair.remoteLanguage?.nativeName ?? "")")
            Button("Accept connection") { pair.accept() }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("Decline", role: .cancel) { pair.disconnect() }
        default:
            ProgressView()
        }
    }

    private var joinLabel: some View {
        Label("Join a conversation", systemImage: "person.2").frame(maxWidth: .infinity)
    }

    private var unavailable: some View {
        Text("Use two nearby iPhones that support Wi-Fi Aware.").font(.footnote)
    }

    private func start(_ role: PhoneRole, device: UInt64? = nil) {
        if role == .host {
            access.refresh()
            if !access.state.allowsTranslation { showPlans = true; return }
        }
        pair.start(role, device: device)
    }
}

struct PairedConversationView: View {
    @ObservedObject var pair: NearbyConversation
    @ObservedObject var settings: SettingsStore
    @ObservedObject var packs: LanguagePackManager
    let openPairMode: () -> Void
    @State private var confirmEnd = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            if let languages = pair.pair {
                HStack {
                    Text(languages.traveler.nativeName)
                    Image(systemName: "arrow.left.arrow.right").font(.caption).foregroundStyle(TranslatorTheme.accent)
                    Text(languages.local.nativeName)
                }
                .font(.headline)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            transcript
            controls
        }
        .foregroundStyle(TranslatorTheme.ink)
        .background(TranslatorTheme.canvas)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { PairModeToolbarButton(action: openPairMode) }
            ToolbarItem(placement: .principal) {
                Label(connectionLabel, systemImage: pair.connection == .connected ? "checkmark.circle.fill" : "wifi.slash")
                    .labelStyle(.titleAndIcon)
                    .font(.headline)
                    .foregroundStyle(pair.connection == .connected ? TranslatorTheme.success : TranslatorTheme.ink)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    settings.value.autoSpeak.toggle()
                    if !settings.value.autoSpeak && pair.phase == .playback { pair.pause() }
                } label: {
                    Image(systemName: settings.value.autoSpeak ? "speaker.wave.2.fill" : "speaker.slash")
                }
                .accessibilityLabel("Speak translations")
                .accessibilityValue(settings.value.autoSpeak ? "On" : "Off")
            }
        }
        .task(id: pair.pair) { if let languages = pair.pair { await packs.checkIfNeeded(languages) } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                pair.pause(reason: .talkInterruption)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue == AVAudioSession.InterruptionType.began.rawValue {
                pair.pause(reason: .talkInterruption)
            }
        }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(pair.record?.turns ?? []) { item in
                    let sent = item.speaker == .traveler
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sent ? "You" : "Partner")
                            .font(.caption.bold()).foregroundStyle(TranslatorTheme.accent)
                        HStack(alignment: .center) {
                            Text(sent ? item.sourceText : item.translatedText)
                                .font(.title3.weight(.medium)).textSelection(.enabled)
                            if !sent {
                                Button("Replay translation", systemImage: "speaker.wave.2") { pair.replay(item) }
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(TranslatorTheme.accent)
                                    .frame(width: 44, height: 44)
                                    .disabled(pair.phase == .playback || pair.phase == .translating || pair.phase == .sending)
                            }
                        }
                        Text(sent ? item.translatedText : item.sourceText)
                            .font(.subheadline).foregroundStyle(TranslatorTheme.muted).textSelection(.enabled)
                        if pair.pending?.id == item.id {
                            Label("Awaiting delivery", systemImage: "clock").font(.caption)
                        }
                    }
                    .padding(14)
                    .relayCard(fill: sent ? TranslatorTheme.partnerPanel : TranslatorTheme.card)
                    .padding(sent ? .leading : .trailing, typeSize.isAccessibilitySize ? 0 : 40)
                    .frame(maxWidth: .infinity, alignment: sent ? .trailing : .leading)
                }
                if let text = pair.draft {
                    Text(text).foregroundStyle(TranslatorTheme.muted)
                        .padding().frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(16)
        }
        .modifier(TranscriptAutoScroll(jumpLabel: "Jump to latest translation") {
            Image(systemName: "arrow.down").frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle()).padding()
        })
        .overlay {
            if pair.record?.turns.isEmpty == true, pair.connection == .connected,
               pair.phase == .paused, let languages = pair.pair,
               ContinuousModePolicy.isReady(pair: languages, readiness: packs.readiness) {
                ContentUnavailableView("Ready to talk", systemImage: "bubble.left.and.bubble.right",
                    description: Text("Tap Play on both phones. Either person can speak first."))
            }
        }
    }

    private var connectionLabel: String {
        switch pair.connection {
        case .connected: "Connected"
        case .ended: "Conversation ended"
        case .reconnecting: "Reconnecting…"
        default: "Disconnected"
        }
    }

    private var status: String {
        if confirmEnd { return "Tap Stop again to disconnect." }
        if pair.phase == .paused && pair.pending != nil { return "Delivering your last translation…" }
        switch pair.phase {
        case .paused: return pair.partnerReady ? "Partner ready · Tap Play" : "Tap Play to listen"
        case .waiting: return "Waiting for your partner to tap Play"
        case .preparing: return "Preparing microphones…"
        case .listening: return "Listening"
        case .speaking: return "Hearing you"
        case .translating: return "Translating…"
        case .partnerSpeaking: return "Partner speaking"
        case .sending: return "Waiting for playback"
        case .playback: return "Playing translation"
        }
    }

    private var wave: TalkWavePhase {
        switch pair.phase {
        case .speaking, .partnerSpeaking: .speaking
        case .translating, .sending, .preparing: .resolving
        case .playback: .playback
        default: .quiet
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let error = pair.error { Text(error).font(.footnote).foregroundStyle(TranslatorTheme.stop) }
            if pair.connection == .connected, let languages = pair.pair {
                if pair.isRunning || ContinuousModePolicy.isReady(pair: languages, readiness: packs.readiness) {
                    microphone
                } else if packs.isWorking || packs.readiness.pair != languages || packs.readiness.listenTraveler == .checking {
                    ProgressView(packs.isWorking ? packs.preparationLabel : "Checking languages…")
                } else if packs.readiness.coreUnavailable || packs.readiness.listenPair == .unavailable {
                    Text("Continuous listening is unavailable for these languages on this iPhone.")
                    Button("Disconnect") { pair.disconnect() }
                } else {
                    if let message = packs.errorMessage { Text(message).font(.footnote) }
                    Button("Download \(packs.readiness.downloadLanguages)") {
                        Task { await packs.install(languages) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                if pair.connection == .reconnecting { ProgressView("Looking for your partner…") }
                if pair.connection == .offline { Button("Try again") { pair.reconnect() }.buttonStyle(.borderedProminent) }
                Button("Done") { pair.disconnect() }
            }
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    private var microphone: some View {
        VStack(spacing: 10) {
            ZStack {
                TalkWaveRibbon(phase: wave)
                Button {
                    confirmEnd = false
                    if pair.phase != .paused { pair.pause() } else { pair.resume() }
                } label: {
                    Image(systemName: pair.phase == .paused ? "play.fill" : "pause.fill")
                        .font(.title2.bold())
                        .frame(width: 70, height: 70)
                        .foregroundStyle(TranslatorTheme.onAccent)
                        .background(TranslatorTheme.accent, in: Circle())
                        .background(TranslatorTheme.canvas, in: Circle().inset(by: -4))
                }
                .accessibilityLabel(pair.phase == .paused ? "Start listening" : "Pause listening")
                .accessibilityIdentifier("pair.play")
                .disabled(pair.phase == .paused && pair.pending != nil)
                if pair.phase == .paused {
                    Button {
                        if confirmEnd { pair.disconnect() } else { confirmEnd = true }
                    } label: {
                        RoundedRectangle(cornerRadius: 3).fill(TranslatorTheme.stop)
                            .frame(width: 16, height: 16).frame(width: 44, height: 44)
                            .background(TranslatorTheme.card, in: Circle())
                            .overlay { Circle().strokeBorder(TranslatorTheme.stop.opacity(0.4)) }
                            .background(TranslatorTheme.canvas, in: Circle().inset(by: -4))
                    }
                    .offset(x: 72)
                    .accessibilityLabel("Stop conversation")
                    .accessibilityIdentifier("pair.stop")
                }
            }
            Text(status).font(.subheadline.weight(.medium))
        }
        .buttonStyle(.plain)
        .task(id: confirmEnd) {
            guard confirmEnd else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            confirmEnd = false
        }
    }
}
