import Foundation
import XCTest
@testable import LocalLingo

@MainActor
final class OnboardingTests: XCTestCase {
    func testLayoutTracksOnlyTheSelectedConversationDestination() {
        var navigation = AppNavigation()
        XCTAssertEqual(navigation.visibleLayout, .faceToFace)
        navigation.talkPath = [.manual]
        XCTAssertEqual(navigation.visibleLayout, .faceToFace)
        navigation.selection = .talk
        XCTAssertEqual(navigation.visibleLayout, .manual)
        navigation.talkPath = []
        XCTAssertEqual(navigation.visibleLayout, .sideBySide)
        navigation.talkPath = [.settings]
        XCTAssertNil(navigation.visibleLayout)
        navigation.selection = .history
        XCTAssertNil(navigation.visibleLayout)
        navigation.selection = .split
        XCTAssertEqual(navigation.visibleLayout, .faceToFace)
    }

    func testLanguageSelectionIsExplicitAndProgressSurvivesRelaunch() throws {
        let suite = "OnboardingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let onboarding = OnboardingStore(defaults: defaults)
        let settings = SettingsStore(defaults: defaults)
        XCTAssertFalse(onboarding.isComplete)
        XCTAssertFalse(onboarding.complete(settings: settings))
        onboarding.progress.step = 2
        onboarding.progress.defaultLanguage = .frenchFrance
        let restored = OnboardingStore(defaults: defaults)
        XCTAssertEqual(restored.progress.step, 2)
        XCTAssertEqual(restored.progress.defaultLanguage, .frenchFrance)
        XCTAssertFalse(restored.complete(settings: settings))
        restored.progress.partnerLanguage = .japaneseJapan
        XCTAssertTrue(restored.complete(settings: settings))
        XCTAssertTrue(OnboardingStore(defaults: defaults).isComplete)
        XCTAssertEqual(OnboardingStore(defaults: defaults).progress.tourPending, true)
        restored.progress.tourPending = false
        XCTAssertEqual(OnboardingStore(defaults: defaults).progress.tourPending, false)
        XCTAssertEqual(settings.value.defaultLanguage, .frenchFrance)
        XCTAssertEqual(settings.value.pair, LanguagePair(traveler: .frenchFrance, local: .japaneseJapan))
        settings.value.pair = settings.value.pair.swapped
        XCTAssertEqual(settings.value.defaultLanguage, .frenchFrance)
    }

    func testSameLanguageAndUnsupportedHindiPairCannotCompleteOnboarding() throws {
        let suite = "OnboardingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let onboarding = OnboardingStore(defaults: defaults)
        let settings = SettingsStore(defaults: defaults)
        onboarding.progress.defaultLanguage = .spanishSpain
        onboarding.progress.partnerLanguage = .spanishSpain
        XCTAssertFalse(onboarding.complete(settings: settings))
        onboarding.progress.partnerLanguage = .hindiIndia
        XCTAssertFalse(onboarding.complete(settings: settings))
        XCTAssertFalse(onboarding.isComplete)
    }

    func testLegacySettingsAdoptExistingLanguageWithoutLosingSettings() throws {
        let data = Data(#"{"pair":{"traveler":"frenchFrance","local":"germanGermany"},"saveHistoryOnDevice":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(settings.defaultLanguage, .frenchFrance)
        XCTAssertTrue(settings.saveHistoryOnDevice)
        XCTAssertEqual(settings.pair.local, .germanGermany)
    }

    func testUnconfiguredAuthenticationKeepsGuestAccessAvailable() {
        let auth = AuthenticationManager(isEnabled: false)
        XCTAssertFalse(auth.isConfigured)
        XCTAssertNil(auth.user)
        XCTAssertFalse(auth.handleURL(URL(string: "test://callback")!))
        auth.signOut()
        XCTAssertNil(auth.errorMessage)
    }
}
