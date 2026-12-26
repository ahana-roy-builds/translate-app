import AVFoundation
import SwiftUI
import Translation

enum TalkDestination: Hashable { case manual, languagePacks, settings, shareApp }

struct AppNavigation {
    enum Tab { case talk, split, history }

    var lastConversationTab: Tab = .split
    var selection: Tab = .split {
        didSet { if selection != .history { lastConversationTab = selection } }
    }
    var talkPath: [TalkDestination] = []
    var splitPath: [TalkDestination] = []

    var visibleLayout: UsageLayout? {
        let path: [TalkDestination]
        switch selection {
        case .history: return nil
        case .talk: path = talkPath
        case .split: path = splitPath
        }
        switch path.last {
        case nil: return selection == .talk ? .sideBySide : .faceToFace
        case .manual: return .manual
        default: return nil
        }
    }

    var showsConversation: Bool {
        switch selection {
        case .talk: talkPath.isEmpty
        case .split: splitPath.isEmpty
        case .history: false
        }
    }
}

struct RootView: View {
    @ObservedObject var container: AppContainer
    @ObservedObject private var settings: SettingsStore
    @ObservedObject private var languagePacks: LanguagePackManager
    @ObservedObject private var onboarding: OnboardingStore
    @ObservedObject private var access: TranslationAccessManager
    @ObservedObject private var continuous: ContinuousConversationCoordinator
    @StateObject private var paired: NearbyConversation
    @State private var showingPairSetup = false
    @State private var pairedHistory: ConversationRecord?
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigation = AppNavigation()
    @State private var confirmedSetupNeeded = false
    @State private var downloadConsentRevision: Int?

    init(container: AppContainer) {
        _container = ObservedObject(wrappedValue: container)
        _paired = StateObject(wrappedValue: NearbyConversation(
            settings: container.settings, access: container.access, history: container.history,
            analytics: container.analytics))
        _settings = ObservedObject(wrappedValue: container.settings)
        _languagePacks = ObservedObject(wrappedValue: container.languagePacks)
        _onboarding = ObservedObject(wrappedValue: container.onboarding)
        _access = ObservedObject(wrappedValue: container.access)
        _continuous = ObservedObject(wrappedValue: container.continuousConversation)
    }

    private var baseScreen: CountedScreen? {
        guard onboarding.isComplete else { return nil }
        if paired.active { return .connectedPhones }
        if navigation.selection == .history { return .history }
        switch navigation.visibleLayout {
        case .faceToFace: return .faceToFace
        case .sideBySide: return .sideBySide
        case .manual: return .manual
        case .connectedPhones: return .connectedPhones
        case nil: return nil
        }
    }

    var body: some View {
        Group {
            if paired.active {
                NavigationStack {
                    PairedConversationView(pair: paired, settings: settings, packs: languagePacks) {
                        if paired.phase != .paused { paired.pause() }
                        showingPairSetup = true
                    }
                }
                .tint(TranslatorTheme.accent)
            } else if onboarding.isComplete {
                GeometryReader { viewport in
                    // Include both system insets so two people across the phone share its physical midpoint.
                    let insets = viewport.safeAreaInsets
                    let centerY = viewport.frame(in: .global).midY + (insets.bottom - insets.top) / 2
                    supportedApp(viewportCenterY: centerY)
                }
            } else {
                OnboardingFlowView(onboarding: onboarding, settings: container.settings,
                                   languagePacks: languagePacks) { navigation.splitPath = [.manual] }
            }
        }
        .translationTask(languagePacks.translationDownloadConfiguration) { session in
            await languagePacks.prepareTranslation(using: session)
        }
        .sheet(isPresented: $access.requestsPaywall, onDismiss: access.paywallDidDismiss) {
            SpeakDuetSubscriptionView(subscription: container.subscription, access: access)
        }
        .onReceive(container.history.didDelete) { id in
            if let current = continuous.record, id == nil || id == current.id {
                continuous.cancelSession()
            }
        }
        .preferredColorScheme(settings.value.appearance.colorScheme)
        .onChange(of: settings.value.continuousTranslationStrategy) { _, _ in
            Task { await languagePacks.check(continuous.displayedPair) }
        }
        .onChange(of: onboarding.isComplete && !paired.active ? navigation.visibleLayout : nil, initial: true) { _, layout in
            guard let layout else { return }
            continuous.analyticsLayout = layout
            container.analytics.record(.layoutOpened, layout: layout)
        }
        .onReceive(languagePacks.pairDownload) { update in
            let analytics = container.analytics
            if let outcome = update.outcome {
                defer { downloadConsentRevision = nil }
                guard downloadConsentRevision == analytics.consentRevision else { return }
                analytics.record(.pairDownloadFinished, pair: update.pair, outcome: outcome)
            } else {
                downloadConsentRevision = analytics.isEnabled ? analytics.consentRevision : nil
                analytics.record(.pairDownloadStarted, pair: update.pair)
            }
        }
        .onChange(of: onboarding.isComplete && navigation.showsConversation && !showingPairSetup && !paired.active && scenePhase == .active, initial: true) { _, active in
            continuous.handleSceneActivity(isActive: active)
        }
        .onChange(of: baseScreen, initial: true) { _, screen in container.analytics.basic?.showBase(screen) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background {
                container.analytics.basic?.backgrounded()
                paired.setForeground(false)
            } else if phase == .active { paired.setForeground(true) }
        }
        // DevicePicker dismisses its own system presentation after selection. Keep the
        // invitation outside that modal stack so dismissal cannot tear down the TCP handshake.
        .allowsHitTesting(!showingPairSetup)
        .accessibilityHidden(showingPairSetup)
        .overlay {
            if showingPairSetup {
                PairSetupView(pair: paired, access: access, subscription: container.subscription) {
                    if !paired.active { paired.resetSetup() }
                    showingPairSetup = false
                }
                .background(TranslatorTheme.canvas.ignoresSafeArea())
            }
        }
        .onChange(of: paired.active) { _, _ in showingPairSetup = false }
        .confirmationDialog("Resume conversation", isPresented: Binding(
            get: { pairedHistory != nil }, set: { if !$0 { pairedHistory = nil } }
        ), presenting: pairedHistory) { saved in
            Button("Reconnect phones") {
                paired.configure(saved: saved)
                showingPairSetup = true
            }
            Button("Continue on this iPhone") { openOnThisPhone(saved) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Only new turns are shared when you reconnect.")
        }
        .environment(\.basicUsageCounts, container.analytics.basic)
        .environmentObject(container.analytics)
    }

    private func openOnThisPhone(_ saved: ConversationRecord) {
        continuous.openConversation(saved)
        confirmedSetupNeeded = false
        let tab = navigation.lastConversationTab
        container.analytics.record(.historyOpened, layout: tab == .split ? .faceToFace : .sideBySide)
        if tab == .split { navigation.splitPath = [] } else { navigation.talkPath = [] }
        navigation.selection = tab
    }

    private func supportedApp(viewportCenterY: CGFloat) -> some View {
        TabView(selection: $navigation.selection) {
            Tab(ConversationLayout.heldPhone.title, systemImage: "mic.fill", value: AppNavigation.Tab.talk) {
                talkStack(layout: .heldPhone, path: $navigation.talkPath, viewportCenterY: viewportCenterY)
            }
            Tab(ConversationLayout.faceToFace.title, systemImage: "rectangle.split.1x2", value: AppNavigation.Tab.split) {
                talkStack(layout: .faceToFace, path: $navigation.splitPath, viewportCenterY: viewportCenterY)
            }
            Tab("History", systemImage: "clock", value: AppNavigation.Tab.history) {
                NavigationStack {
                    HistoryView(store: container.history, settings: settings) { saved in
                        if saved.pairedConversation == true { pairedHistory = saved }
                        else { openOnThisPhone(saved) }
                    }
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Menu {
                                    ShareSpeakDuetMenuItem()
                                    NavigationLink(value: TalkDestination.settings) {
                                        Label("Settings", systemImage: "gearshape")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                .accessibilityLabel("More options")
                            }
                        }
                        .navigationDestination(for: TalkDestination.self, destination: destination)
                }
            }
        }
        .tint(TranslatorTheme.accent)
        .onReceive(
            NotificationCenter.default.publisher(
                for: AVSpeechSynthesizer.availableVoicesDidChangeNotification
            )
        ) { _ in
            Task {
                container.languagePacks.invalidateCatalog()
                await container.languagePacks.check(paired.pair ?? continuous.displayedPair)
            }
        }
    }

    private func talkStack(layout: ConversationLayout, path: Binding<[TalkDestination]>, viewportCenterY: CGFloat) -> some View {
        NavigationStack(path: path) {
            ContinuousConversationView(
                coordinator: continuous, settings: settings, subscription: container.subscription,
                network: container.network, languagePacks: languagePacks, capabilities: container.capabilities,
                layout: layout, viewportCenterY: viewportCenterY, confirmedSetupNeeded: $confirmedSetupNeeded,
                isVisible: navigation.showsConversation && navigation.selection == (layout == .faceToFace ? .split : .talk),
                openManualConversation: { path.wrappedValue.append(.manual) },
                openPairMode: {
                    paired.configure()
                    showingPairSetup = true
                }
            )
            .environmentObject(onboarding)
            .navigationDestination(for: TalkDestination.self, destination: destination)
        }
    }

    @ViewBuilder
    private func destination(_ route: TalkDestination) -> some View {
        switch route {
        case .manual:
            ConversationView(orchestrator: container.conversation, settings: settings, capabilities: container.capabilities,
                             continuing: continuous.record) { updated in
                if continuous.record?.id == updated.id { continuous.openConversation(updated, fromHistory: false) }
            }
        case .languagePacks:
            LanguagePacksView(manager: languagePacks, settings: settings)
        case .shareApp:
            ShareSpeakDuetView()
        case .settings:
            SettingsView(
                settings: settings, subscription: container.subscription, access: access,
                authentication: container.authentication, history: container.history, languagePacks: languagePacks,
                onlineClient: container.onlineClient, capabilities: container.capabilities
            )
        }
    }

}
