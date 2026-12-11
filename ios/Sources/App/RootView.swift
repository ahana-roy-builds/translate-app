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
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigation = AppNavigation()
    @State private var confirmedSetupNeeded = false
    @State private var downloadConsentRevision: Int?

    init(container: AppContainer) {
        _container = ObservedObject(wrappedValue: container)
        _paired = StateObject(wrappedValue: NearbyConversation(language: container.settings.value.defaultLanguage, access: container.access))
        _settings = ObservedObject(wrappedValue: container.settings)
        _languagePacks = ObservedObject(wrappedValue: container.languagePacks)
        _onboarding = ObservedObject(wrappedValue: container.onboarding)
        _access = ObservedObject(wrappedValue: container.access)
        _continuous = ObservedObject(wrappedValue: container.continuousConversation)
    }

    private var baseScreen: CountedScreen? {
        guard onboarding.isComplete else { return nil }
        if navigation.selection == .history { return .history }
        switch navigation.visibleLayout {
        case .faceToFace: return .faceToFace
        case .sideBySide: return .sideBySide
        case .manual: return .manual
        case nil: return nil
        }
    }

    var body: some View {
        Group {
            if onboarding.isComplete {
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
        .onChange(of: onboarding.isComplete ? navigation.visibleLayout : nil, initial: true) { _, layout in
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
        .onChange(of: onboarding.isComplete && navigation.showsConversation && !showingPairSetup && paired.remoteLanguage == nil && scenePhase == .active, initial: true) { _, active in
            continuous.handleSceneActivity(isActive: active)
        }
        .onChange(of: baseScreen, initial: true) { _, screen in container.analytics.basic?.showBase(screen) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background { container.analytics.basic?.backgrounded() }
        }
        .sheet(isPresented: $showingPairSetup, onDismiss: {
            if paired.remoteLanguage == nil { paired.disconnect() }
        }) {
            PairSetupView(pair: paired)
        }
        #if DEBUG
        .onChange(of: onboarding.isComplete, initial: true) { _, complete in
            if complete && ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.pairedScreenshot") {
                paired.installScreenshotFixture()
            }
        }
        #endif
        .onChange(of: paired.remoteLanguage) { _, language in
            if language != nil {
                navigation.talkPath = []
                navigation.selection = .talk
                showingPairSetup = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { paired.disconnect() }
        }
        .environment(\.basicUsageCounts, container.analytics.basic)
        .environmentObject(container.analytics)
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
                        continuous.openConversation(saved)
                        confirmedSetupNeeded = false
                        let tab = navigation.lastConversationTab
                        container.analytics.record(.historyOpened, layout: tab == .split ? .faceToFace : .sideBySide)
                        if tab == .split { navigation.splitPath = [] } else { navigation.talkPath = [] }
                        navigation.selection = tab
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
                await container.languagePacks.check(continuous.displayedPair)
            }
        }
    }

    private func talkStack(layout: ConversationLayout, path: Binding<[TalkDestination]>, viewportCenterY: CGFloat) -> some View {
        NavigationStack(path: path) {
            Group {
                if layout == .heldPhone && paired.remoteLanguage != nil {
                    PairedConversationView(pair: paired, openPairMode: { showingPairSetup = true })
                } else {
                    ContinuousConversationView(
                        coordinator: continuous, settings: settings, subscription: container.subscription,
                        network: container.network, languagePacks: languagePacks, capabilities: container.capabilities,
                        layout: layout, viewportCenterY: viewportCenterY, confirmedSetupNeeded: $confirmedSetupNeeded,
                        isVisible: navigation.showsConversation && navigation.selection == (layout == .faceToFace ? .split : .talk),
                        openManualConversation: { path.wrappedValue.append(.manual) },
                        openPairMode: {
                            paired.language = settings.value.defaultLanguage
                            showingPairSetup = true
                        }
                    )
                    .environmentObject(onboarding)
                }
            }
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
