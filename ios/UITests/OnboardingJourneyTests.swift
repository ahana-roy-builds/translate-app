import CoreImage
import StoreKitTest
import XCTest

@MainActor
final class OnboardingJourneyTests: XCTestCase {
    func testUsageSharingIsOptionalAndCanBeChangedInSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests"]
        app.launch()

        XCTAssertFalse(app.switches["onboarding.basicCounts"].exists)
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue"] {
            tap(id, in: app)
        }
        let basic = app.switches["onboarding.basicCounts"].firstMatch
        let welcome = app.switches["onboarding.usageSharing"].firstMatch
        let finish = app.buttons["onboarding.finish"]
        XCTAssertTrue(basic.waitForExistence(timeout: 15))
        XCTAssertEqual(basic.value as? String, "1")
        XCTAssertEqual(welcome.value as? String, "0")
        XCTAssertEqual(finish.label, "Share basic analytics and finish")
        attach(app, named: "Usage sharing in onboarding")
        XCTAssertTrue(app.buttons["onboarding.decline"].isHittable)
        tap("Privacy details", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Read the privacy policy"].firstMatch.exists)
        attach(app, named: "Analytics privacy details")
        tap("Privacy details", in: app)
        tapSwitch(welcome)
        XCTAssertEqual(finish.label, "Share both and finish")
        tapSwitch(basic)
        XCTAssertEqual(finish.label, "Share advanced analytics and finish")
        tapSwitch(welcome)
        XCTAssertEqual(finish.label, "Finish without sharing")
        tapSwitch(welcome)
        app.terminate()
        app.launchArguments.append("SpeakDuet.UITests.returning")
        app.launch()
        XCTAssertTrue(finish.waitForExistence(timeout: 10))
        XCTAssertEqual(finish.label, "Share advanced analytics and finish")
        tap("onboarding.finish", in: app)
        tap("tour.skip", in: app)
        openSettings(in: app)
        let settings = app.switches["settings.usageSharing"].firstMatch
        scrollTo(settings, in: app)
        XCTAssertEqual(settings.value as? String, "1")
        let basicSetting = app.switches["settings.basicCounts"].firstMatch
        XCTAssertEqual(basicSetting.value as? String, "0")
        attach(app, named: "Usage sharing in Settings")
        tapSwitch(settings)
        XCTAssertEqual(settings.value as? String, "0")

        app.terminate()
        app.launch()
        openSettings(in: app)
        scrollTo(settings, in: app)
        XCTAssertEqual(settings.value as? String, "0")
        tapSwitch(settings)
        XCTAssertEqual(settings.value as? String, "1")
        XCTAssertFalse(welcome.exists)

        app.terminate()
        app.launchArguments = ["SpeakDuet.UITests"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.decline", "tour.skip"] {
            tap(id, in: app)
        }
        openSettings(in: app)
        scrollTo(settings, in: app)
        XCTAssertEqual(settings.value as? String, "0")
        XCTAssertEqual(basicSetting.value as? String, "0")
    }

    func testShareAppShowsQRCodeAndShareLinkFromConversationMenu() throws {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.next", "tour.skip"] {
            tap(id, in: app)
        }
        tap("talk.more", in: app)
        tap("Share Speak Duet", in: app)
        let qrCode = app.images["shareApp.qrCode"]
        XCTAssertTrue(qrCode.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shareApp.link"].exists)

        let screenshot = try XCTUnwrap(qrCode.screenshot().image.cgImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                               options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let result = detector.features(in: CIImage(cgImage: screenshot)).compactMap { $0 as? CIQRCodeFeature }
        XCTAssertEqual(result.first?.messageString, "https://apps.apple.com/app/id6831840361")
        attach(app, named: "Share QR code")
    }

    func testPairModeOpensFromMainToolbarAndCanBeDismissed() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.pairedScreenshot"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.next", "tour.skip"] {
            tap(id, in: app)
        }
        let pairMode = app.buttons["talk.pair-mode"]
        XCTAssertTrue(pairMode.isHittable)
        pairMode.tap()
        XCTAssertTrue(app.navigationBars["Connect Phones"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["pair.offline-instructions"].exists)
        XCTAssertTrue(app.buttons["pair.invite"].exists)
        XCTAssertTrue(app.buttons["Join a conversation"].exists)
        XCTAssertEqual(app.switches["pair.remember"].value as? String, "0")
        attach(app, named: "Connect Phones setup")
        app.navigationBars["Connect Phones"].buttons["Cancel"].tap()
        XCTAssertTrue(pairMode.waitForExistence(timeout: 5))
    }

    func testJoinStaysVisibleWhenPickerDismissesAndSupportsRetry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.pairedScreenshot",
                               "SpeakDuet.UITests.pickerDismissal"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip", "talk.pair-mode"] {
            tap(id, in: app)
        }
        for attempt in 1...2 {
            tap("Join a conversation", in: app)
            tap("Select nearby iPhone", in: app)
            XCTAssertTrue(app.buttons["Select nearby iPhone"].waitForNonExistence(timeout: 3))
            let back = app.buttons["Back"]
            XCTAssertTrue(back.waitForExistence(timeout: 3))
            XCTAssertFalse(back.waitForNonExistence(timeout: 1.5))
            XCTAssertTrue(app.navigationBars["Connect Phones"].exists)
            if attempt == 1 {
                attach(app, named: "Connecting after selecting a partner")
                back.tap()
            } else {
                app.navigationBars["Connect Phones"].buttons["Cancel"].tap()
            }
        }
        XCTAssertTrue(app.buttons["talk.pair-mode"].waitForExistence(timeout: 5))
    }

    func testPairedScreenshotShowsBothTextsAndDisconnects() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.pairedScreenshot"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.next", "tour.skip", "talk.pair-mode"] {
            tap(id, in: app)
        }
        app.buttons["Join a conversation"].tap()
        XCTAssertTrue(app.staticTexts["Where is the train station?"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.buttons["History"].exists)
        XCTAssertTrue(app.staticTexts["¿Dónde está la estación de tren?"].exists)
        XCTAssertTrue(app.staticTexts["Está a dos calles de aquí, a la izquierda."].exists)
        XCTAssertTrue(app.staticTexts["It’s two blocks from here, on the left."].exists)
        XCTAssertTrue(app.buttons["pair.play"].waitForExistence(timeout: 10))
        attach(app, named: "Paired Side by Side transcript")
        app.buttons["pair.stop"].tap()
        XCTAssertTrue(app.staticTexts["Tap Stop again to disconnect."].waitForExistence(timeout: 2))

        app.buttons["talk.pair-mode"].tap()
        let disconnect = app.buttons["pair.disconnect"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        attach(app, named: "Connect Phones connected controls")
        disconnect.tap()
        XCTAssertTrue(app.buttons["talk.pair-mode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Where is the train station?"].exists)
        XCTAssertTrue(app.tabBars.buttons["Face to Face"].waitForExistence(timeout: 5))
        attach(app, named: "Return after disconnect")
    }

    func testSubscriberCanChooseLanguagesAndVisitAccount() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.needsDownload", "SpeakDuet.UITests.captureSetup"]
        app.launch()
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 10))
        attach(app, named: "Welcome")
        tap("onboarding.continue", in: app)
        tap("onboarding.language.fr-FR", in: app)
        attach(app, named: "First language")
        tap("onboarding.continue", in: app)
        tap("onboarding.language.ja-JP", in: app)
        attach(app, named: "Partner language")
        tap("onboarding.continue", in: app)
        XCTAssertTrue(app.staticTexts["Getting things ready"].waitForExistence(timeout: 5))
        attach(app, named: "Preparing languages")
        tap("onboarding.finish", in: app)
        XCTAssertTrue(app.buttons["tour.next"].waitForExistence(timeout: 15))
        attach(app, named: "Tour languages")
        tap("tour.next", in: app)
        XCTAssertEqual(app.buttons["tour.skip"].frame.midY, app.buttons["tour.next"].frame.midY, accuracy: 3)
        attach(app, named: "Tour of conversation modes")
        tap("tour.next", in: app)
        XCTAssertTrue(app.buttons["tour.microphone"].isHittable)
        attach(app, named: "Tour microphone")
        tap("tour.next", in: app)
        XCTAssertEqual(app.buttons["talk.primary-microphone"].label, "Start continuous conversation")
        tap("talk.more", in: app)
        let replayTour = app.buttons["talk.replay-tour"]
        XCTAssertTrue(replayTour.waitForExistence(timeout: 5))
        replayTour.tap()
        tap("tour.skip", in: app)
        XCTAssertTrue(app.tabBars.buttons["Side by Side"].waitForExistence(timeout: 10))
        attach(app, named: "Speak Duet Talk")
        openSettings(in: app)
        XCTAssertTrue(app.staticTexts["Default language"].waitForExistence(timeout: 5))
        let appearance = app.segmentedControls["settings.appearance"]
        XCTAssertTrue(appearance.buttons["Automatic"].isSelected)
        appearance.buttons["Dark"].tap()
        XCTAssertTrue(appearance.buttons["Dark"].isSelected)
        attach(app, named: "Relay dark settings")
        app.navigationBars["Settings"].buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["Side by Side"].tap()
        tap("talk.partner-language", in: app)
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        attach(app, named: "Relay dark language picker")
        app.buttons["Done"].tap()
        openSettings(in: app)
        XCTAssertTrue(appearance.buttons["Dark"].isSelected)
        appearance.buttons["Light"].tap()
        XCTAssertTrue(appearance.buttons["Light"].isSelected)
        appearance.buttons["Automatic"].tap()
        attach(app, named: "Default language in Settings")
        scrollTo(app.buttons["Manage subscription"], in: app)
        attach(app, named: "Subscription account controls")
        let account = app.buttons["Account"].firstMatch
        scrollTo(account, in: app)
        account.tap()
        XCTAssertTrue(app.staticTexts["Account sign-in isn’t available in this build yet. You can continue without an account."].waitForExistence(timeout: 5))
        attach(app, named: "Guest account")
    }

    func testSubscriberCanSwitchConversationLayouts() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        let partner = app.buttons["talk.partner-language"]
        let owner = app.buttons["talk.traveler-language"]
        XCTAssertTrue(owner.waitForExistence(timeout: 10))
        let swap = app.buttons["talk.swap-languages"]
        let mic = app.buttons["talk.primary-microphone"]
        let bottom = app.staticTexts["talk.seat-language.traveler"]
        let top = app.staticTexts["talk.seat-language.local"]
        XCTAssertEqual(partner.frame.midY, owner.frame.midY, accuracy: 4)
        XCTAssertLessThan(owner.frame.midX, swap.frame.midX)
        XCTAssertLessThan(swap.frame.midX, partner.frame.midX)
        XCTAssertEqual(swap.frame.midX, mic.frame.midX, accuracy: 4)
        XCTAssertLessThan(swap.frame.maxY, top.frame.midY)
        XCTAssertLessThan(top.frame.midY, mic.frame.midY)
        XCTAssertLessThan(mic.frame.midY, bottom.frame.midY)
        let status = app.staticTexts["talk.session-status"]
        XCTAssertEqual(mic.frame.minY - top.frame.maxY, bottom.frame.minY - mic.frame.maxY, accuracy: 2)
        XCTAssertLessThan(bottom.frame.minY - status.frame.maxY, 28)
        FaceToFaceFrames(app).assertBalanced()
        XCTAssertEqual(bottom.label, "English")
        XCTAssertEqual(top.label, "Español")
        tap("talk.swap-languages", in: app)
        XCTAssertEqual(bottom.label, "Español")
        XCTAssertEqual(top.label, "English")
        XCTAssertTrue(owner.label.contains("Spanish"))
        XCTAssertTrue(partner.label.contains("English"))
        tap("talk.swap-languages", in: app)
        XCTAssertFalse(app.buttons["Subscription"].exists)
        attach(app, named: "Wave ribbon ready")
        let talk = app.tabBars.buttons["Side by Side"]
        let split = app.tabBars.buttons["Face to Face"]
        let history = app.tabBars.buttons["History"]
        XCTAssertTrue(split.isSelected)
        XCTAssertLessThan(talk.frame.midX, split.frame.midX)
        XCTAssertLessThan(split.frame.midX, history.frame.midX)
        XCTAssertFalse(app.tabBars.buttons["Settings"].exists)
        talk.tap()
        XCTAssertTrue(talk.isSelected)
        XCTAssertFalse(top.exists)
        XCTAssertEqual(partner.frame.midY, owner.frame.midY, accuracy: 4)
        history.tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        attach(app, named: "History before saving a conversation")
        openSettings(in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        split.tap()
        XCTAssertTrue(top.waitForExistence(timeout: 5))

        app.terminate()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.returning", "SpeakDuet.UITests.previewUsed"]
        app.launch()
        XCTAssertTrue(history.waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Speak Duet Pro"].exists)
        history.tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        split.tap()
        tap("talk.primary-microphone", in: app)
        assertPaywallPresented(in: app)
    }

    func testReleaseSubscriptionScreens() throws {
        continueAfterFailure = false
        let catalog = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "LocalLingo", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: catalog)
        session.resetToDefaultState()
        defer { session.resetToDefaultState() }
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.previewUsed"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip", "talk.primary-microphone"] {
            tap(id, in: app)
        }
        let subscribe = app.buttons["paywall.subscribe"]
        let hasPlans = subscribe.waitForExistence(timeout: 15)
        if !hasPlans, app.staticTexts["Subscription Unavailable"].exists {
            throw XCTSkip("The simulator storefront cannot serve the local catalog. Use a simulator matching the Xcode SDK for release screenshots.")
        }
        XCTAssertTrue(hasPlans, app.debugDescription)
        func plan(_ title: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        let monthly = plan("Monthly"), annual = plan("Annual")
        XCTAssertTrue(monthly.exists && annual.exists, app.debugDescription)
        XCTAssertTrue(subscribe.label.contains("59.99"), subscribe.label)
        attach(app, named: "Annual subscription")
        monthly.tap()
        XCTAssertTrue(subscribe.label.contains("8.99"), subscribe.label)
        attach(app, named: "Monthly subscription")
        let renewal = app.staticTexts["Automatically renews unless canceled."]
        scrollTo(renewal, in: app)
        XCTAssertTrue(renewal.isHittable && subscribe.isHittable)
        attach(app, named: "Subscription renewal disclosure")
        scrollTo(annual, in: app)
        annual.tap()
        XCTAssertTrue(subscribe.label.contains("59.99"), subscribe.label)
    }

    func testNewUserCanReachConversationBeforePaywall() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.silentSession"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.next", "tour.next"] {
            tap(id, in: app)
        }
        tap("tour.microphone", in: app)
        let mic = app.buttons["talk.primary-microphone"]
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 12))
        XCTAssertFalse(app.buttons["talk.end"].exists)
        XCTAssertFalse(app.staticTexts["Speak Duet Pro"].exists)
    }

    func testTourMicStartsFocusedConversationAndEndRestoresBothLayouts() throws {
#if !targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SPEAK_DUET_LIVE_MIC"] == "1",
                          "Requires an iPhone with English–Spanish listening available.")
#endif
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.silentSession"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.next", "tour.next"] {
            tap(id, in: app)
        }
        let tourMic = app.buttons["tour.microphone"]
        XCTAssertTrue(tourMic.waitForExistence(timeout: 5))
        let readyMicY = tourMic.frame.midY
        XCTAssertEqual(readyMicY, app.frame.midY, accuracy: 1)
        tourMic.tap()
        let title = app.navigationBars.staticTexts["Speak Duet"]
        for tab in ["Face to Face", "Side by Side"] {
            if tab == "Side by Side" {
                app.tabBars.buttons[tab].tap()
                tap("talk.primary-microphone", in: app)
            }
            let mic = app.buttons["talk.primary-microphone"]
            XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 12))
            if tab == "Face to Face" {
                XCTAssertEqual(mic.frame.midY, readyMicY, accuracy: 1, "Listening moved the Face to Face mic")
                FaceToFaceFrames(app).assertBalanced()
                XCTAssertEqual(title.frame.midX, app.frame.midX, accuracy: 1, "End displaced the navigation title")
            }
            XCTAssertFalse(app.tabBars.buttons["History"].isHittable)
            XCTAssertFalse(app.buttons["talk.traveler-language"].exists)
            XCTAssertFalse(app.buttons["talk.end"].exists)
            attach(app, named: "Focused \(tab)")
#if targetEnvironment(simulator)
            let sessionStatus = app.staticTexts["talk.session-status"]
            let listeningMicY = mic.frame.midY
            XCTAssertTrue(sessionStatus.wait(for: \.label, toEqual: "Tap to pause", timeout: 8))
            XCTAssertEqual(mic.frame.midY, listeningMicY, accuracy: 1)
            XCTAssertTrue(sessionStatus.wait(for: \.label, toEqual: "Listening", timeout: 4))
            if tab == "Face to Face" {
                XCTAssertTrue(sessionStatus.wait(for: \.label, toEqual: "Tap to pause", timeout: 10))
            }
#endif
            mic.tap()
            XCTAssertTrue(mic.wait(for: \.label, toEqual: "Resume listening", timeout: 5))
            if tab == "Face to Face" {
                XCTAssertEqual(mic.frame.midY, readyMicY, accuracy: 1, "Pausing moved the Face to Face mic")
            }
            XCTAssertTrue(app.tabBars.buttons["History"].isHittable)
            let stop = app.buttons["talk.end"]
            XCTAssertTrue(stop.waitForExistence(timeout: 5))
            attach(app, named: "Paused \(tab)")
            XCTAssertEqual(mic.frame.midX, app.frame.midX, accuracy: 1)
            XCTAssertEqual(stop.frame.midY, mic.frame.midY, accuracy: 1)
            XCTAssertEqual(stop.frame.width, 44, accuracy: 1)
            XCTAssertEqual(stop.frame.height, 44, accuracy: 1)
            XCTAssertEqual(stop.frame.minX - mic.frame.maxX, 14, accuracy: 1)
            if tab == "Face to Face" {
                stop.tap()
                let status = app.staticTexts["talk.session-status"]
                XCTAssertTrue(status.wait(for: \.label, toEqual: "Tap Stop again to clear.", timeout: 3))
                XCTAssertGreaterThan(status.frame.midY, mic.frame.maxY)
                attach(app, named: "Paused Face to Face with clear prompt")
                XCTAssertTrue(status.wait(for: \.label, toEqual: "Listening paused", timeout: 8))
                XCTAssertEqual(mic.label, "Resume listening")
            }
            confirmClear(in: app)
            XCTAssertTrue(mic.wait(for: \.label, toEqual: "Start continuous conversation", timeout: 10))
            XCTAssertTrue(app.tabBars.buttons["History"].isHittable)
            app.buttons["talk.traveler-language"].tap()
            XCTAssertTrue(app.navigationBars["First Language"].waitForExistence(timeout: 5))
            tap("Done", in: app)
            if tab == "Face to Face" {
                XCTAssertEqual(mic.frame.midY, readyMicY, accuracy: 1, "Ending moved the Face to Face mic")
                FaceToFaceFrames(app).assertBalanced()
                XCTAssertEqual(title.frame.midX, app.frame.midX, accuracy: 1)
                XCUIDevice.shared.orientation = .landscapeLeft
                let upperPanel = app.descendants(matching: .any)["talk.seat.local"].firstMatch
                let rotated = NSPredicate { _, _ in
                    app.frame.width > app.frame.height && upperPanel.frame.height >= 44
                }
                let rotation = XCTNSPredicateExpectation(predicate: rotated, object: upperPanel)
                let rotationResult = XCTWaiter.wait(for: [rotation], timeout: 5)
                XCTAssertEqual(rotationResult, .completed)
                FaceToFaceFrames(app).assertBalanced()
                XCTAssertTrue(app.buttons["talk.swap-languages"].isHittable)
                let screen = XCUIScreen.main.screenshot()
                XCTAssertGreaterThan(screen.image.size.width, screen.image.size.height)
                let landscapeAttachment = XCTAttachment(screenshot: screen)
                landscapeAttachment.name = "Face to Face landscape"
                landscapeAttachment.lifetime = .keepAlways
                add(landscapeAttachment)
                mic.tap()
                XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 12))
                FaceToFaceFrames(app).assertBalanced()
                confirmClear(in: app)
                XCTAssertTrue(app.buttons["talk.swap-languages"].waitForExistence(timeout: 5))
                XCUIDevice.shared.orientation = .portrait
            }
        }
    }

    func testOpenSavedConversationInEachLayoutAndEndWithOriginalDefaults() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.silentSession"]
        let id = UUID().uuidString
        app.launchEnvironment["SPEAK_DUET_UI_HISTORY"] = """
        {"id":"\(id)","createdAt":700000000,"updatedAt":700000000,"title":"Station visit","languageA":"en-US",
         "languageB":"fr-FR","turns":[{"id":"\(UUID().uuidString)","sequence":3,"speaker":"local",
         "sourceLocale":"fr-FR","targetLocale":"en-US","sourceText":"Bonjour","translatedText":"Hello",
         "userEdited":true,"createdAt":700000000,"entities":[]}]}
        """
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        let mic = app.buttons["talk.primary-microphone"]
        for layout in ["Face to Face", "Side by Side"] {
            if layout == "Side by Side" { app.tabBars.buttons[layout].tap() }
            app.tabBars.buttons["History"].tap()
            let row = app.buttons["history.row.\(id)"]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            if layout == "Face to Face" { attach(app, named: "Saved conversations") }
            row.tap()
            XCTAssertTrue(mic.wait(for: \.label, toEqual: "Resume listening", timeout: 8))
            XCTAssertTrue(app.tabBars.buttons[layout].isSelected)
            XCTAssertEqual(app.buttons["talk.partner-language"].label, "Second language, French")
            for phrase in ["Bonjour", "Hello"] {
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", phrase)).firstMatch.exists)
            }
            attach(app, named: "Resumed \(layout)")
            if layout == "Face to Face" {
                tap("talk.end", in: app)
                XCTAssertTrue(app.staticTexts["talk.session-status"].wait(for: \.label, toEqual: "Tap Stop again to clear.", timeout: 3))
            }
            tap("talk.primary-microphone", in: app)
            XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 10))
            confirmClear(in: app)
            XCTAssertTrue(mic.wait(for: \.label, toEqual: "Start continuous conversation", timeout: 8))
            XCTAssertEqual(app.buttons["talk.partner-language"].label, "Second language, Spanish")
            XCTAssertFalse(app.buttons["talk.end"].exists)
        }

        app.terminate()
        app.launchArguments += ["SpeakDuet.UITests.returning", "SpeakDuet.UITests.missingFrenchTranslation"]
        app.launch()
        tap("History", in: app)
        tap("history.row.\(id)", in: app)
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Resume listening", timeout: 5))
        XCTAssertFalse(app.buttons["talk.confirm-download"].exists)
        mic.tap()
        XCTAssertTrue(app.buttons["talk.confirm-download"].waitForExistence(timeout: 5))
        tap("Not now", in: app)
        XCTAssertEqual(mic.label, "Resume listening")

        app.terminate()
        app.launchArguments.removeAll { $0 == "SpeakDuet.UITests.subscribed" }
        app.launchArguments.append("SpeakDuet.UITests.previewUsed")
        app.launch()
        tap("History", in: app)
        tap("history.row.\(id)", in: app)
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Resume listening", timeout: 5))
        mic.tap()
        assertPaywallPresented(in: app)
        tap("Done", in: app)
        XCTAssertEqual(mic.label, "Resume listening")
    }

    func testRelayControlsDuringLiveConversation() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SPEAK_DUET_LIVE_MIC"] == "1",
                          "Requires an English–Hindi iPhone with live microphone testing enabled and a quiet interval.")
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed"]
        app.launch()
        defer { app.terminate() }
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.hi-IN", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        let playback = app.buttons["talk.spoken-translations"]
        if playback.value as? String == "On" { playback.tap() }
        let mic = app.buttons["talk.primary-microphone"]
        let readyFrames = FaceToFaceFrames(app)
        attach(app, named: "Face to Face ready on iPhone")
        tap("talk.primary-microphone", in: app)
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 30))
        attach(app, named: "Relay listening in English and Hindi")
        let listeningFrames = FaceToFaceFrames(app)
        readyFrames.assertBalanced()
        listeningFrames.assertBalanced()
        XCTAssertFalse(app.buttons["talk.traveler-language"].exists)
        XCTAssertFalse(app.tabBars.buttons["History"].exists)
        XCTAssertFalse(app.buttons["talk.end"].exists)
        mic.tap()
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Resume listening", timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["History"].isHittable)
        mic.tap()
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 15))
        let status = app.staticTexts["talk.session-status"]
        XCTAssertTrue(status.wait(for: \.label, toEqual: "Paused after 20 seconds of silence", timeout: 60))
        XCTAssertEqual(mic.label, "Resume listening")
        XCTAssertTrue(app.buttons["talk.end"].isHittable)
        mic.tap()
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Pause listening", timeout: 15))
        XCTAssertFalse(app.tabBars.buttons["History"].exists)
        confirmClear(in: app)
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Start continuous conversation", timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["History"].isHittable)
        XCTAssertTrue(app.buttons["talk.traveler-language"].isHittable)
    }

    func testMissingLanguagesKeepTalkVisibleUntilSetupIsRequested() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.needsDownload", "SpeakDuet.UITests.retryFrench"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        tap("talk.partner-language", in: app)
        tap("talk.local-language.fr-FR", in: app)
        let setup = app.buttons["talk.language-setup"].firstMatch
        XCTAssertTrue(setup.waitForExistence(timeout: 10))
        let owner = app.buttons["talk.traveler-language"], partner = app.buttons["talk.partner-language"]
        XCTAssertEqual(partner.frame.midY, owner.frame.midY, accuracy: 4)
        XCTAssertFalse(app.buttons["Download and Verify"].exists)
        tap("talk.primary-microphone", in: app)
        XCTAssertTrue(app.buttons["talk.confirm-download"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["talk.confirm-download"].label, "Download French")
        attach(app, named: "Download French in Face to Face")
        tap("Not now", in: app)
        tap("talk.language-setup", in: app)
        tap("talk.confirm-download", in: app)
        XCTAssertTrue(setup.wait(for: \.label, toEqual: "Try again", timeout: 5))
        setup.tap()
        XCTAssertTrue(app.staticTexts["talk.session-status"].wait(for: \.label, toEqual: "Start conversation", timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Face to Face"].isSelected)
        XCTAssertFalse(app.navigationBars["Language Packs"].exists)
        XCTAssertFalse(setup.exists)
    }

    func testTranslationOnlyWarningIsRecheckedWhenTheMicIsTapped() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.missingFrenchTranslation"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        tap("talk.partner-language", in: app)
        tap("talk.local-language.fr-FR", in: app)
        let mic = app.buttons["talk.primary-microphone"], setup = app.buttons["talk.language-setup"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        let enabled = NSPredicate(format: "enabled == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: mic)], timeout: 5), .completed)
        XCTAssertFalse(setup.exists)
        mic.tap()
        XCTAssertTrue(app.buttons["talk.confirm-download"].waitForExistence(timeout: 5))
        tap("Not now", in: app)
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Language Packs"].exists)
        XCTAssertFalse(app.buttons["Download and Verify"].exists)
    }

    func testManualOnlyPairOpensManualConversation() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.manualOnly"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue"] {
            tap(id, in: app)
        }
        XCTAssertTrue(app.staticTexts["This iPhone supports manual turns for this pair. Tap a speaker’s mic to record, then tap again to translate."].waitForExistence(timeout: 5))
        tap("onboarding.continue", in: app)
        tap("onboarding.finish", in: app)
        XCTAssertTrue(app.navigationBars["Manual conversation"].waitForExistence(timeout: 10))
        attach(app, named: "Manual conversation")
    }

    func testReopenLanguagePacksAndSpanishDetailsFromSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        openSettings(in: app)
        for _ in 0..<2 {
            tap("settings.languagePacks", in: app)
            let spanish = app.buttons["languagePacks.es-ES"].firstMatch
            scrollTo(spanish, in: app)
            spanish.tap()
            let detail = app.navigationBars["Spanish"]
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            detail.buttons.element(boundBy: 0).tap()
            let list = app.navigationBars["Language Packs"]
            XCTAssertTrue(list.waitForExistence(timeout: 5))
            list.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
    }

    func testDownloadAndReleaseHindiFromDetails() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "SpeakDuet.UITests.needsDownload"]
        app.launch()
        for id in ["onboarding.continue", "onboarding.language.en-US", "onboarding.continue",
                   "onboarding.language.es-ES", "onboarding.continue", "onboarding.finish", "tour.skip"] {
            tap(id, in: app)
        }
        openSettings(in: app)
        tap("settings.languagePacks", in: app)
        attach(app, named: "Language packs")
        let hindi = app.buttons["languagePacks.hi-IN"].firstMatch
        scrollTo(hindi, in: app)
        hindi.tap()
        XCTAssertTrue(app.buttons["languagePacks.downloadListen"].waitForExistence(timeout: 5))
        attach(app, named: "Hindi pack details")
        tap("languagePacks.downloadListen", in: app)
        let release = app.buttons["Release Listen reservation"]
        XCTAssertTrue(release.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["languagePacks.downloadListen"].exists)
        release.tap()
        XCTAssertTrue(app.buttons["languagePacks.downloadListen"].waitForExistence(timeout: 5))
    }

    func testWelcomeAtLargestAccessibilityTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["SpeakDuet.UITests", "SpeakDuet.UITests.subscribed", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Speak two languages. Have one conversation"].waitForExistence(timeout: 10))
        attach(app, named: "Welcome accessibility XXXL")
        tap("onboarding.continue", in: app)
        tap("onboarding.language.en-US", in: app)
        tap("onboarding.continue", in: app)
        XCTAssertTrue(app.staticTexts["What language does the other person speak?"].waitForExistence(timeout: 5))
        attach(app, named: "Language selection accessibility XXXL")
    }

    private func openSettings(in app: XCUIApplication) {
        tap("More options", in: app)
        tap("Settings", in: app)
    }

    private func assertPaywallPresented(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        // These controls belong to the presented paywall even while StoreKit loads.
        // The separate StoreKit-catalog journey verifies both plans and renewal prices.
        XCTAssertTrue(app.buttons["Restore Purchases"].waitForExistence(timeout: 10), app.debugDescription)
    }

    private func confirmClear(in app: XCUIApplication) {
        let mic = app.buttons["talk.primary-microphone"]
        if mic.label == "Pause listening" { mic.tap() }
        XCTAssertTrue(mic.wait(for: \.label, toEqual: "Resume listening", timeout: 8))
        let stop = app.buttons["talk.end"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        XCTAssertTrue(app.staticTexts["talk.session-status"].wait(for: \.label, toEqual: "Tap Stop again to clear.", timeout: 3))
        XCTAssertEqual(mic.label, "Resume listening")
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5))
    }

    private func tap(_ identifier: String, in app: XCUIApplication) {
        let button = app.buttons[identifier].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), identifier)
        scrollTo(button, in: app)
        button.tap()
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<14 {
            if element.isHittable { return }
            app.swipeUp()
        }
        XCTFail("Could not reach \(element)")
    }

    private func tapSwitch(_ element: XCUIElement) {
        // A SwiftUI Form can expose the whole labeled row as the switch.
        let trailingEdge = element.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        trailingEdge.tap()
    }

    private func attach(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private struct FaceToFaceFrames {
        let screen: CGRect
        let mic: CGRect
        let upper: CGRect
        let lower: CGRect

        @MainActor init(_ app: XCUIApplication) {
            screen = app.frame
            mic = app.buttons["talk.primary-microphone"].frame
            upper = app.descendants(matching: .any)["talk.seat.local"].firstMatch.frame
            lower = app.descendants(matching: .any)["talk.seat.traveler"].firstMatch.frame
            print("Face to Face geometry: screen \(screen), mic \(mic), upper \(upper), lower \(lower)")
        }

        func assertBalanced(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(mic.midX, screen.midX, accuracy: 1, file: file, line: line)
            XCTAssertEqual(mic.midY, screen.midY, accuracy: 1, file: file, line: line)
            XCTAssertGreaterThanOrEqual(upper.height, 44, file: file, line: line)
            XCTAssertEqual(upper.height, lower.height, accuracy: 1, file: file, line: line)
            XCTAssertEqual(mic.midY - upper.maxY, lower.minY - mic.midY, accuracy: 1, file: file, line: line)
        }
    }
}
