import Combine
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import LocalLingo

final class ContinuousTranscriptPresentationTests: XCTestCase {
    func testNewestTurnUsesHighestSequenceRegardlessOfArrayOrder() {
        let first = turn(sequence: 2)
        let newest = turn(sequence: 9)
        let middle = turn(sequence: 5)

        XCTAssertEqual(
            ContinuousTranscriptPresentation.newestTurnID(
                in: [newest, first, middle]
            ),
            newest.id
        )
    }

    func testNewestTurnIsNilForEmptyTranscript() {
        XCTAssertNil(ContinuousTranscriptPresentation.newestTurnID(in: []))
    }

    func testNewestTurnScalesToMaximumTranscriptLength() {
        let turns = (0..<500).reversed().map { turn(sequence: $0) }

        XCTAssertEqual(
            ContinuousTranscriptPresentation.newestTurnID(in: turns),
            turns.first?.id
        )
    }

    func testPlaybackPresentationTracksAvailabilityAndActivity() {
        XCTAssertEqual(
            ContinuousTurnPlaybackPresentation.resolve(
                isActive: false,
                canReplay: true
            ),
            .ready
        )
        XCTAssertEqual(
            ContinuousTurnPlaybackPresentation.resolve(
                isActive: true,
                canReplay: false
            ),
            .playing
        )
        XCTAssertEqual(
            ContinuousTurnPlaybackPresentation.resolve(
                isActive: false,
                canReplay: false
            ),
            .temporarilyUnavailable
        )
        XCTAssertEqual(
            ContinuousTurnPlaybackPresentation.resolve(
                isActive: true,
                canReplay: true
            ),
            .playing
        )
    }

    func testOnlyReadyPlaybackPresentationIsEnabled() {
        XCTAssertTrue(ContinuousTurnPlaybackPresentation.ready.isEnabled)
        XCTAssertFalse(ContinuousTurnPlaybackPresentation.playing.isEnabled)
        XCTAssertFalse(
            ContinuousTurnPlaybackPresentation.temporarilyUnavailable.isEnabled
        )
        XCTAssertEqual(
            ContinuousTurnPlaybackPresentation.playing.systemImage,
            "speaker.wave.2.fill"
        )
        XCTAssertEqual(
            ContinuousTurnPlaybackPresentation.ready.systemImage,
            "speaker.wave.2"
        )
    }

    func testRibbonShowsSpeechOverPendingWorkAndStopsOnPause() {
        XCTAssertEqual(TalkWavePhase(state: .listening, speaking: false, replaying: false), .quiet)
        XCTAssertEqual(TalkWavePhase(state: .catchingUp(pendingTurns: 1), speaking: true, replaying: false), .speaking)
        XCTAssertEqual(TalkWavePhase(state: .catchingUp(pendingTurns: 1), speaking: false, replaying: false), .resolving)
        XCTAssertEqual(TalkWavePhase(state: .pausedForPlayback, speaking: true, replaying: false), .playback)
        XCTAssertEqual(TalkWavePhase(state: .ended, speaking: false, replaying: true), .playback)
        XCTAssertEqual(TalkWavePhase(state: .paused(.user), speaking: true, replaying: false), .quiet)
    }

    func testInterruptedActionAndParticipantLabels() {
        XCTAssertEqual(ContinuousTalkPresentation.primaryAction(for: .interrupted), .resume)
        XCTAssertEqual(ParticipantLabels(.spanishSpain).checkLanguage, "Revisa el idioma detectado")
        XCTAssertEqual(ParticipantLabels(.spanishSpain).swapLanguage, "Cambiar el idioma detectado")
    }

    func testOnlyTheSelectedConversationCanKeepListening() {
        var navigation = AppNavigation()
        XCTAssertTrue(navigation.showsConversation)
        navigation.splitPath = [.settings]
        XCTAssertFalse(navigation.showsConversation)
        navigation.selection = .talk
        XCTAssertTrue(navigation.showsConversation)
        navigation.talkPath = [.manual]
        XCTAssertFalse(navigation.showsConversation)
        navigation.selection = .history
        navigation.splitPath = []
        XCTAssertFalse(navigation.showsConversation)
        navigation.selection = .split
        XCTAssertTrue(navigation.showsConversation)
    }

    func testLegacyTalkTabPreferencePreservesManualLayout() throws {
        let data = Data(#"{"talkLayout":"heldPhone","layout":"faceToFace","saveHistoryOnDevice":true}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(settings.layout, .faceToFace)
        XCTAssertTrue(settings.saveHistoryOnDevice)
    }

    @MainActor
    func testFaceToFacePanelsFollowWhenBottomSpeakerTranslationReplacesDraft() async throws {
        try await assertTranscriptFollowsLongTranslation(faceToFace: true)
    }

    @MainActor
    func testSideBySideFollowsWhenLongTranslationReplacesDraft() async throws {
        try await assertTranscriptFollowsLongTranslation(faceToFace: false)
    }

    @MainActor
    private func assertTranscriptFollowsLongTranslation(faceToFace: Bool) async throws {
        let transcript = TranscriptScrollFixture()
        transcript.turns = (0..<16).map {
            turn(sequence: $0, sourceText: "Previous turn \($0)", translatedText: "Traducción anterior \($0)")
        }
        transcript.pending = [16: ContinuousDraft(language: .englishUS, text: "Short original",
                                                  confidence: 0.9, score: 0.9)]
        let controller = UIHostingController(rootView: TranscriptScrollFixtureView(transcript: transcript, faceToFace: faceToFace))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 570)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }

        func scrollViews(in view: UIView) -> [UIScrollView] {
            if let scrollView = view as? UIScrollView { return [scrollView] }
            return view.subviews.flatMap(scrollViews(in:))
        }

        try await Task.sleep(for: .milliseconds(250))
        let panels = scrollViews(in: controller.view).filter { $0.contentSize.height > $0.bounds.height }
        XCTAssertEqual(panels.count, faceToFace ? 2 : 1)
        let previousContentHeights = panels.map { $0.contentSize.height }

        transcript.turns.append(turn(sequence: 16, sourceText: "Short original",
                                     translatedText: String(repeating: "Esta es una traducción que ocupa varias líneas. ", count: 8)))
        transcript.pending = [:]
        try await Task.sleep(for: .milliseconds(350))

        XCTAssertTrue(zip(panels, previousContentHeights).contains { $0.contentSize.height > $1 + 80 })
        for panel in panels {
            let bottomOffset = panel.contentSize.height - panel.bounds.height + panel.adjustedContentInset.bottom
            XCTAssertEqual(panel.contentOffset.y, bottomOffset, accuracy: 4)
        }
    }

    @MainActor
    func testWaveRibbonExchangeAtPhoneSize() async throws {
        let first = turn(sequence: 0, sourceText: "Where is the station?", translatedText: "¿Dónde está la estación?")
        let early = ContinuousDraft(language: .englishUS, text: "Where is the", confidence: 0.9, score: 0.9)
        let reply = ContinuousDraft(language: .spanishSpain, text: "A cinco minutos a pie.", confidence: 0.9, score: 0.9)
        let longTurn = turn(sequence: 1, speaker: .local, sourceLocale: "es-ES", targetLocale: "en-US",
                            sourceText: "Está a cinco minutos a pie. Siga por esta calle y gire a la derecha después de la biblioteca.",
                            translatedText: "It’s a five-minute walk. Follow this street and turn right after the library.")

        func capture(_ name: String, _ turns: [ConversationTurn], _ pending: [Int: ContinuousDraft],
                     _ live: ContinuousDraft?, _ phase: TalkWavePhase, dark: Bool = false, large: Bool = false) async throws {
            func panel(_ side: SpeakerSide) -> some View {
                TalkParticipantPanel(side: side, language: LanguagePair().source(for: side), turns: turns,
                                     pending: pending, live: live,
                                     allowsCorrection: false, playbackID: phase == .playback ? turns.last?.id : nil, canReplay: { _ in true },
                                     correct: { _ in }, replay: { _ in })
            }
            let split = VStack(spacing: 0) {
                panel(.local).rotationEffect(.degrees(180))
                TalkWaveRibbon(phase: phase)
                panel(.traveler)
            }
            .environment(\.dynamicTypeSize, large ? .accessibility2 : .large)
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: 390, height: 570)
            let controller = UIHostingController(rootView: split)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 570)
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = controller
            window.isHidden = false
            defer { window.isHidden = true }
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            let bounds = controller.view.bounds
            let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
                XCTAssertTrue(controller.view.drawHierarchy(in: bounds, afterScreenUpdates: true))
            }
            attach(image, name: name)
        }
        try await capture("First words", [], [:], early, .speaking)
        try await capture("Waiting for translation", [], [0: early], nil, .resolving)
        try await capture("First translation", [first], [:], nil, .quiet)
        try await capture("Spoken translation playback", [first], [:], nil, .playback)
        try await capture("Partner replies", [first], [:], reply, .speaking, dark: true)
        let shortReply = turn(sequence: 1, speaker: .local, sourceLocale: "es-ES", targetLocale: "en-US",
                              sourceText: "Está cerca.", translatedText: "It’s nearby.")
        try await capture("Relay conversation history", [first, shortReply], [:], nil, .quiet)
        try await capture("Long reply at accessibility size", [first, longTurn], [:], nil, .quiet, large: true)
    }

    @MainActor
    func testTurnRowsRenderAtDefaultAndAccessibilityTextSizes() throws {
        let older = turn(
            sequence: 2,
            sourceText: "Where is the nearest train station?",
            translatedText: "¿Dónde está la estación de tren más cercana?"
        )
        let newest = turn(
            sequence: 9,
            speaker: .local,
            sourceLocale: AppLanguage.spanishSpain.code,
            targetLocale: AppLanguage.englishUS.code,
            sourceText: "Está a dos calles, junto al hotel.",
            translatedText: "It is two blocks away, next to the hotel."
        )

        let standard = try renderFixture(older: older, newest: newest)
        let accessibility = try renderFixture(
            older: older,
            newest: newest,
            dynamicTypeSize: .accessibility3
        )

        XCTAssertGreaterThan(standard.size.height, 200)
        XCTAssertGreaterThan(accessibility.size.height, standard.size.height)
        attach(standard, name: "continuous-transcript-standard")
        attach(accessibility, name: "continuous-transcript-accessibility")
    }

    @MainActor
    private func renderFixture(
        older: ConversationTurn,
        newest: ConversationTurn,
        dynamicTypeSize: DynamicTypeSize = .large
    ) throws -> UIImage {
        let content = VStack(spacing: 0) {
            row(older, isNewest: false)
            row(newest, isNewest: true)
        }
        .frame(width: 390)
        .padding(.vertical, 12)
        .background(Color(uiColor: .systemBackground))
        .environment(\.dynamicTypeSize, dynamicTypeSize)

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.uiImage else {
            throw XCTSkip("SwiftUI could not render the transcript fixture.")
        }
        return image
    }

    @MainActor
    private func row(_ turn: ConversationTurn, isNewest: Bool) -> some View {
        ContinuousTurnRow(
            turn: turn,
            isNewest: isNewest,
            allowsLanguageCorrection: true,
            isReviewedPlaybackActive: false,
            canReplayTranslation: true,
            onSwapLanguage: {},
            onReplayTranslation: {}
        )
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func turn(
        sequence: Int,
        speaker: SpeakerSide = .traveler,
        sourceLocale: String = AppLanguage.englishUS.code,
        targetLocale: String = AppLanguage.spanishSpain.code,
        sourceText: String = "Hello",
        translatedText: String = "Hola"
    ) -> ConversationTurn {
        ConversationTurn(
            id: UUID(),
            sequence: sequence,
            speaker: speaker,
            sourceLocale: sourceLocale,
            targetLocale: targetLocale,
            sourceText: sourceText,
            translatedText: translatedText,
            userEdited: false,
            createdAt: Date(timeIntervalSince1970: TimeInterval(sequence)),
            entities: [],
            route: .local,
            recognitionConfidence: 0.95
        )
    }
}


@MainActor
private final class TranscriptScrollFixture: ObservableObject {
    @Published var turns: [ConversationTurn] = []
    @Published var pending: [Int: ContinuousDraft] = [:]
}

private struct TranscriptScrollFixtureView: View {
    @ObservedObject var transcript: TranscriptScrollFixture
    let faceToFace: Bool

    var body: some View {
        if faceToFace {
            VStack(spacing: 0) {
                panel(.local).rotationEffect(.degrees(180))
                panel(.traveler)
            }
        } else {
            ContinuousTranscriptView(turns: transcript.turns, draft: transcript.pending[16], pair: LanguagePair(),
                                     allowsLanguageCorrection: false, reviewedPlaybackTurnID: nil,
                                     canReplayTranslation: { _ in true }, onSwapLanguage: { _ in },
                                     onReplayTranslation: { _ in })
        }
    }

    private func panel(_ side: SpeakerSide) -> some View {
        TalkParticipantPanel(side: side, language: LanguagePair().source(for: side), turns: transcript.turns,
                             pending: transcript.pending, live: nil, allowsCorrection: false, playbackID: nil,
                             canReplay: { _ in true }, correct: { _ in }, replay: { _ in })
    }
}
