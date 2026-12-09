import Combine
import Foundation
#if DEBUG && targetEnvironment(simulator)
import AVFoundation
#endif

@MainActor
final class AppContainer: ObservableObject {
    let capabilities: AppCapabilities
    let settings: SettingsStore
    let buildIdentity: AppBuildIdentity?
    let subscription: SubscriptionManager
    let access: TranslationAccessManager
    let onboarding: OnboardingStore
    let analytics: ProductAnalytics
    let authentication: AuthenticationManager
    let network: NetworkStatus
    let history: HistoryStore
    let onlineClient: any OnlineTranslationClient
    let languagePacks: LanguagePackManager
    let conversation: ConversationOrchestrator
    let continuousConversation: ContinuousConversationCoordinator

    init() {
        let capabilities = AppCapabilities()
        buildIdentity = AppBuildIdentity(bundle: .main)
        let defaults: UserDefaults
        let subscription: SubscriptionManager
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests") {
            defaults = UserDefaults(suiteName: "SpeakDuet.UITests")!
            if !ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.returning") {
                defaults.removePersistentDomain(forName: "SpeakDuet.UITests")
            }
            let subscribed = ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.subscribed")
            let entitlement = subscribed
                ? ProEntitlement(state: .active, expirationDate: Date.now.addingTimeInterval(30 * 86_400))
                : ProEntitlement()
            subscription = SubscriptionManager(isEnabled: capabilities.subscriptionsEnabled, defaults: defaults, entitlementLoader: { entitlement })
        } else {
            defaults = .standard
            subscription = SubscriptionManager(isEnabled: capabilities.subscriptionsEnabled)
        }
#else
        defaults = .standard
        subscription = SubscriptionManager(isEnabled: capabilities.subscriptionsEnabled)
#endif
        // SettingsStore writes its marker during initialization, including on older builds.
        let freshInstall = defaults.object(forKey: "LocalLingo.AppSettings.v1") == nil &&
            defaults.object(forKey: "SpeakDuet.Onboarding.v1") == nil &&
            defaults.object(forKey: "SpeakDuet.UsageSharing.enabled") == nil
        let basic = BasicUsageCounts.configured(defaults: defaults, freshInstall: freshInstall)
        let settings = SettingsStore(defaults: defaults, capabilities: capabilities)
        let access = TranslationAccessManager(subscription: subscription, isRequired: capabilities.translationAccessRequired,
                                              previewDefaults: defaults)
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.previewUsed") {
            access.recordConversationPreviewUse()
        }
#endif
        self.access = access
        onboarding = OnboardingStore(defaults: defaults)
        let reporter: (any UsageReporting)?
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests") {
            reporter = UITestUsageReporter()
        } else {
            reporter = capabilities.accountsEnabled ? FirebaseUsageReporter() : nil
        }
#else
        reporter = capabilities.accountsEnabled ? FirebaseUsageReporter() : nil
#endif
        analytics = ProductAnalytics(defaults: defaults, reporter: reporter, basic: basic)
        subscription.analytics = analytics
        authentication = AuthenticationManager(isEnabled: capabilities.accountsEnabled)
        let network = NetworkStatus()
#if DEBUG
        let history: HistoryStore
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests"),
           let fixture = ProcessInfo.processInfo.environment["SPEAK_DUET_UI_HISTORY"],
           let record = try? JSONDecoder().decode(ConversationRecord.self, from: Data(fixture.utf8)) {
            history = HistoryStore(local: LocalHistoryStore(inMemory: true))
            settings.value.saveHistoryOnDevice = true
            history.saveOnDevice(record, enabled: true)
        } else {
            history = HistoryStore()
        }
#else
        let history = HistoryStore()
#endif
        let speech = AppleSpeechRecognitionEngine()
        let translation = AppleTranslationEngine()
        let synthesis = AppleSpeechSynthesisEngine()
        let local = LocalConversationPipeline(recognition: speech, translation: translation)
        let playback = PlaybackService(synthesis: synthesis)
        let client = OnlineTranslationClientFactory.make(
            capabilities: capabilities,
            bundle: .main,
            expectedBuildIdentity: buildIdentity
        )
        let online = OnlineConversationPipeline(client: client) { subscription.entitlementJWS }

        self.capabilities = capabilities
        self.settings = settings; self.subscription = subscription; self.network = network; self.history = history; onlineClient = client
        var packSpeech: any SpeechAssetManaging = speech
        var packEngine: (OnDeviceTranslationStrategy) -> any TranslationEngine = { AppleTranslationEngine(strategy: $0) }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests") {
            let assets = UITestLanguageAssets()
            packSpeech = assets
            packEngine = { _ in assets }
        }
#endif
        languagePacks = LanguagePackManager(
            speech: packSpeech,
            translationForStrategy: packEngine,
            preferredStrategy: { settings.value.continuousTranslationStrategy },
            synthesis: synthesis
        )
        conversation = ConversationOrchestrator(
            audio: AudioCaptureService(),
            local: local,
            online: online,
            playback: playback,
            settings: settings,
            network: network,
            subscription: subscription,
            history: history,
            access: access,
            onlineFeaturesEnabled: capabilities.onlineFeaturesEnabled
        )
        var capture: any MicrophoneCapturing = MicrophoneCaptureSession()
        var recognition: any ContinuousSpeechRecognizing = AppleContinuousSpeechRecognizer()
        var bidirectional: any ContinuousBidirectionalTranslating = ContinuousBidirectionalTranslationEngine()
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.silentSession") {
            capture = UITestSilentMicrophone()
            let speech = UITestSilentSpeech()
            recognition = speech
            bidirectional = speech
        }
#endif
        continuousConversation = ContinuousConversationCoordinator(
            capture: capture,
            voiceActivity: SileroVoiceActivityDetector(),
            recognition: recognition,
            translation: bidirectional,
            playback: PlaybackService(synthesis: AppleSpeechSynthesisEngine()),
            settings: settings,
            history: history,
            access: access
        )
        conversation.analytics = analytics
        continuousConversation.analytics = analytics
    }
}

#if DEBUG
@MainActor
private final class UITestLanguageAssets: SpeechAssetManaging, TranslationEngine {
    private var locales: [Locale] = ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.needsDownload")
        ? [] : AppLanguage.conversationLanguages.map(\.locale)

    private var failNextFrenchInstall = ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.retryFrench")

    func inventorySnapshot() async -> SpeechAssetInventorySnapshot {
        .init(maximumReservedLocales: 32, reservedLocales: locales)
    }

    func assetReadiness(locale: Locale) async -> ComponentReadiness {
        locales.contains(locale) ? .ready : .downloadRequired
    }

    func continuousAssetReadiness(pair: LanguagePair) async -> ComponentReadiness {
        ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.manualOnly") ? .unavailable : .ready
    }

    func reserveAssets(locale: Locale) async throws { locales.append(locale) }
    func releaseAssets(reservedLocale: Locale) async -> Bool {
        locales.removeAll { $0 == reservedLocale }
        return true
    }

    func installAssets(locale: Locale, onProgress: @escaping @MainActor (Double) -> Void) async throws {
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.captureSetup") {
            try await Task.sleep(for: .seconds(3))
        }
        if locale == AppLanguage.frenchFrance.locale && failNextFrenchInstall {
            failNextFrenchInstall = false
            throw PipelineError.assetsUnavailable("The download was interrupted.")
        }
        if !locales.contains(locale) { locales.append(locale) }
        onProgress(1)
    }

    func installContinuousAssets(pair: LanguagePair, onProgress: @escaping @MainActor (Double) -> Void) async throws {
        onProgress(1)
    }

    func availability(source: Locale.Language, target: Locale.Language) async -> ComponentReadiness {
        if ProcessInfo.processInfo.arguments.contains("SpeakDuet.UITests.missingFrenchTranslation"),
           [source, target].contains(where: { $0.languageCode?.identifier == "fr" }) {
            return .downloadRequired
        }
        return .ready
    }
    func prepare(source: Locale.Language, target: Locale.Language) async throws {}
    func translate(_ text: String, source: Locale.Language, target: Locale.Language) async throws -> String {
        throw PipelineError.noSpeech
    }
    func cancel() {}
}

#endif

@MainActor
enum OnlineTranslationClientFactory {
    static func make(
        capabilities: AppCapabilities,
        bundle: Bundle,
        expectedBuildIdentity: AppBuildIdentity?
    ) -> any OnlineTranslationClient {
        guard capabilities.onlineFeaturesEnabled else {
            return UnavailableOnlineTranslationClient()
        }
        guard let baseURLString = bundle.object(forInfoDictionaryKey: "API_BASE_URL") as? String,
              let baseURL = URL(string: baseURLString) else {
            preconditionFailure("API_BASE_URL is not a valid URL.")
        }
        return GoogleConversationClient(
            baseURL: baseURL,
            expectedBuildIdentity: expectedBuildIdentity
        )
    }
}

#if DEBUG && targetEnvironment(simulator)
// Exercise the real session lifecycle without recording the Mac's microphone.
@MainActor
private final class UITestSilentMicrophone: MicrophoneCapturing {
    var onCaptureInterrupted: ((CaptureLifecycleEvent) -> Void)?
    var onCaptureLimitReached: (() -> Void)?
    var onCaptureFailed: ((String) -> Void)?
    private(set) var isActive = false

    func requestPermission() async -> Bool { true }

    func start(generation: UUID, onBuffer: @escaping @MainActor (CapturedAudioBuffer) async throws -> CaptureBufferDisposition) throws -> UUID {
        isActive = true
        return generation
    }

    func stop() async throws { isActive = false }
    func cancel() { isActive = false }
}

@MainActor
private final class UITestSilentSpeech: ContinuousSpeechRecognizing, ContinuousBidirectionalTranslating {
    func start(pair: LanguagePair, onDraft: @escaping @MainActor (ContinuousDraft?) -> Void,
               onFailure: @escaping @MainActor (Error) -> Void) async throws {}
    func append(_ buffer: AVAudioPCMBuffer, at audioTime: AVAudioTime?) throws {}
    func beginUtterance(at start: CMTime) {}
    func takeDraft(in range: CMTimeRange, onRevision: @escaping @MainActor (ContinuousDraft?) -> Void) -> ContinuousDraft? { nil }
    func finishInput() throws -> CMTime? { nil }
    func finalizeUtterance(in range: CMTimeRange) async throws -> LanguageDecision { throw PipelineError.noSpeech }
    func cancelAnalysis(before time: CMTime) {}
    func stop() {}
    func prepare(pair: LanguagePair, strategy: OnDeviceTranslationStrategy) async throws {}
    func translate(_ text: String, speaker: SpeakerSide, pair: LanguagePair) async throws -> String { throw PipelineError.noSpeech }
    func cancel() {}
}
#endif
