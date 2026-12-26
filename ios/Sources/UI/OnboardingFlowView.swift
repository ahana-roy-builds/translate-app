import SwiftUI

struct OnboardingFlowView: View {
    @ObservedObject var onboarding: OnboardingStore
    @ObservedObject var settings: SettingsStore
    @ObservedObject var languagePacks: LanguagePackManager
    let openManualConversation: () -> Void
    @EnvironmentObject private var analytics: ProductAnalytics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var setupAttempt = 0
    @State private var checkedPair = false

    private var step: Int { onboarding.progress.step }
    private var selectedPair: LanguagePair? {
        guard let language = onboarding.progress.defaultLanguage,
              let partner = onboarding.progress.partnerLanguage else { return nil }
        return LanguagePair(traveler: language, local: partner)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ProgressView(value: Double(step + 1), total: analytics.isAvailable ? 5 : 4)
                        .accessibilityLabel("Setup step \(step + 1) of \(analytics.isAvailable ? 5 : 4)")
                    switch step {
                    case 0:
                        SpeakDuetLogo(height: 150)
                            .frame(maxWidth: .infinity)
                        Text("Speak two languages. Have one conversation")
                            .font(dynamicTypeSize.isAccessibilitySize ? .title.bold() : .largeTitle.bold())
                        Text("Tap the mic once and take turns speaking. Speak Duet translates when you pause.")
                        Text("Speech and translation run on this iPhone.").foregroundStyle(.secondary)
                        nextButton("Get started") {
                            onboarding.progress.step = 1
                        }
                    case 1:
                        Text("What language do you speak?").font(.largeTitle.bold())
                        Text("This will be your default. You can change it anytime in Settings.").foregroundStyle(.secondary)
                        languageChoices(isDefault: true)
                        nextButton("Continue") { onboarding.progress.step = 2 }
                            .disabled(onboarding.progress.defaultLanguage == nil)
                    case 2:
                        Text("What language does the other person speak?").font(.largeTitle.bold())
                        Text("You chose \(onboarding.progress.defaultLanguage?.nativeName ?? ""). Choose the language you’ll hear back.").foregroundStyle(.secondary)
                        languageChoices(isDefault: false)
                        if let pair = selectedPair { pairLabel(pair) }
                        nextButton("Continue") {
                            if let selectedPair { settings.value.pair = selectedPair }
                            onboarding.progress.step = 3
                        }.disabled(selectedPair == nil)
                    case 3:
                        Text("Getting things ready").font(.largeTitle.bold())
                        if let pair = selectedPair {
                            pairLabel(pair)
                            VStack(alignment: .leading, spacing: 16) { setupControls(for: pair) }
                                .task(id: setupAttempt) { await prepare(pair) }
                        }
                    default:
                        sharingChoices
                    }
                }
                .padding(24)
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if step == 4 {
                    VStack(spacing: 10) {
                        Text("These choices can be changed anytime in Settings.")
                            .font(.footnote).foregroundStyle(TranslatorTheme.muted)
                            .multilineTextAlignment(.center)
                        Button(action: complete) {
                            Text(finishTitle).font(.headline).frame(maxWidth: .infinity)
                        }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .accessibilityIdentifier("onboarding.finish")
                        if basicChoice || advancedChoice {
                            Button("Finish without sharing") {
                                onboarding.progress.basicSharing = false
                                onboarding.progress.advancedSharing = false
                                complete()
                            }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("onboarding.decline")
                        }
                    }
                    .frame(maxWidth: 512)
                    .padding(.horizontal, 24).padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(TranslatorTheme.canvas)
                }
            }
            .background(TranslatorTheme.canvas)
            .id(step)
            .navigationTitle("Speak Duet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step > 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back") {
                            checkedPair = false
                            onboarding.progress.step = step == 4 ? 2 : step - 1
                        }
                            .disabled(languagePacks.isWorking)
                    }
                }
            }
        }
        .tint(TranslatorTheme.accent)
    }

    private var basicChoice: Bool { onboarding.progress.basicSharing ?? true }
    private var advancedChoice: Bool { onboarding.progress.advancedSharing ?? false }

    private var finishTitle: String {
        switch (basicChoice, advancedChoice) {
        case (true, true): "Share both and finish"
        case (true, false): "Share basic analytics and finish"
        case (false, true): "Share advanced analytics and finish"
        case (false, false): "Finish without sharing"
        }
    }

    private var sharingChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose what you share").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text("Help improve Speak Duet by choosing which usage data to share. Your audio and conversation text are never included in analytics.")
                .foregroundStyle(TranslatorTheme.muted)
            VStack(spacing: 0) {
                AnalyticsSwitchList(
                    basic: Binding(get: { basicChoice }, set: { onboarding.progress.basicSharing = $0 }),
                    advanced: Binding(get: { advancedChoice }, set: { onboarding.progress.advancedSharing = $0 }),
                    location: "onboarding"
                )
            }
            .padding().relayCard()
        }
    }

    private func prepare(_ pair: LanguagePair) async {
        checkedPair = false
        await languagePacks.check(pair)
        guard !Task.isCancelled, step == 3, pair == selectedPair else { return }
        checkedPair = true
        let status = languagePacks.readiness
        if status.isReady(requiringVoices: false) {
            finish(pair, outcome: .alreadyReady)
        } else if !status.coreUnavailable && !status.manualOnlyReady {
            await languagePacks.install(pair) { ready in
                if ready.isReady(requiringVoices: false) { finish(pair, outcome: .downloaded) }
            }
        }
    }

    private func pairLabel(_ pair: LanguagePair) -> some View {
        Text("\(pair.traveler.nativeName) ↔ \(pair.local.nativeName)").font(.title3.bold())
    }

    @ViewBuilder
    private func setupControls(for pair: LanguagePair) -> some View {
        let status = languagePacks.readiness
        if !checkedPair || languagePacks.isWorking {
            TalkWaveRibbon(phase: .resolving)
            HStack {
                ProgressView()
                Text(languagePacks.preparationLabel)
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(TranslatorTheme.softAccent, in: Capsule())
            if let progress = languagePacks.installationProgress { ProgressView(value: progress) }
            if languagePacks.isWorking {
                Button("Cancel download") { languagePacks.cancelInstallation() }
            }
        } else if status.manualOnlyReady {
            Text("This iPhone supports manual turns for this pair. Tap a speaker’s mic to record, then tap again to translate.")
            let textOnly = settings.value.autoSpeak && !status.isManualReady(requiringVoices: true)
            if textOnly { Text("The voices for this pair are unavailable. Starting in text mode turns off Auto Speak in Settings.") }
            nextButton(textOnly ? "Start with Auto Speak off" : "Start manual conversation") { finish(pair, outcome: .manual) }
        } else {
            if status.coreUnavailable {
                Text("This pair is unavailable on this iPhone.")
            } else {
                if let error = languagePacks.errorMessage { Text(error).foregroundStyle(.secondary) }
                nextButton("Try again") { setupAttempt += 1 }
            }
            Button("Choose another language") {
                checkedPair = false
                onboarding.progress.step = 2
            }
        }
    }

    private func finish(_ pair: LanguagePair, outcome: UsageOutcome) {
        guard step == 3, pair == selectedPair, !onboarding.isComplete else { return }
        onboarding.progress.preparationOutcome = outcome
        onboarding.progress.disableAutoSpeak = outcome == .manual && !languagePacks.readiness.isManualReady(requiringVoices: true)
        if analytics.isAvailable {
            onboarding.progress.step = 4
        } else {
            complete()
        }
    }

    private func complete() {
        guard !onboarding.isComplete, let pair = selectedPair, let outcome = onboarding.progress.preparationOutcome,
              onboarding.complete(settings: settings) else { return }
        analytics.finishOnboarding(basic: basicChoice, advanced: advancedChoice)
        analytics.basic?.record(.setupComplete)
        analytics.record(.onboardingCompleted, pair: pair, layout: outcome == .manual ? .manual : .faceToFace,
                         outcome: outcome)
        if outcome == .manual {
            if onboarding.progress.disableAutoSpeak == true {
                settings.value.autoSpeak = false
            }
            openManualConversation()
        }
    }

    private func nextButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
            .padding(.vertical, 3)
        }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: TranslatorTheme.cornerRadius))
            .foregroundStyle(TranslatorTheme.onAccent)
            .controlSize(.large)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("onboarding.continue")
    }

    private func languageChoices(isDefault: Bool) -> some View {
        VStack(spacing: 8) {
            ForEach(AppLanguage.conversationLanguages.filter { language in
                isDefault || onboarding.progress.defaultLanguage.map {
                    LocalConversationLanguagePolicy.supports(LanguagePair(traveler: $0, local: language))
                } == true
            }) { language in
                let selected = (isDefault ? onboarding.progress.defaultLanguage : onboarding.progress.partnerLanguage) == language
                Button {
                    if isDefault {
                        onboarding.progress.defaultLanguage = language
                        onboarding.progress.partnerLanguage = nil
                    } else { onboarding.progress.partnerLanguage = language }
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(language.nativeName).font(.headline)
                            Text(language.displayName).font(.caption).foregroundStyle(.secondary)
                            if isDefault, isSuggested(language) {
                                Text("Suggested for this iPhone").font(.caption2).foregroundStyle(TranslatorTheme.accent)
                            }
                        }
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? TranslatorTheme.accent : TranslatorTheme.muted)
                    }
                    .padding()
                    .relayCard(border: selected ? TranslatorTheme.accent : TranslatorTheme.edge)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityIdentifier("onboarding.language.\(language.code)")
            }
        }
    }

    private func isSuggested(_ language: AppLanguage) -> Bool {
        guard let preferred = Locale.preferredLanguages.first else { return false }
        return language.locale.language.languageCode == Locale(identifier: preferred).language.languageCode
    }
}
