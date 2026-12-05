import AVFoundation
import CoreMedia
import Speech
import XCTest
@testable import LocalLingo

final class ContinuousSpeechRecognitionPolicyTests: XCTestCase {
    func testCandidateUsesApprovedWeightedScore() throws {
        let transcript = Transcript(
            text: "Where is the station?",
            isFinal: true,
            confidence: 0.8,
            lowConfidenceFraction: 0.25
        )

        let candidate = try XCTUnwrap(ContinuousLanguageDecisionPolicy.makeCandidate(
            language: .englishUS,
            transcript: transcript,
            constrainedLanguageProbability: 0.9
        ))

        XCTAssertEqual(candidate.score, 0.8, accuracy: 0.000_001)
        XCTAssertEqual(candidate.confidence, 0.8)
        XCTAssertEqual(candidate.lowConfidenceFraction, 0.25)
    }

    func testMissingConfidenceAndLanguageProbabilityUseNeutralDefaults() throws {
        let candidate = try XCTUnwrap(ContinuousLanguageDecisionPolicy.makeCandidate(
            language: .englishUS,
            transcript: Transcript(
                text: "Where is the station?",
                isFinal: false,
                confidence: nil,
                lowConfidenceFraction: 0
            ),
            constrainedLanguageProbability: nil
        ))

        XCTAssertEqual(candidate.score, 0.6, accuracy: 0.000_001)
        XCTAssertNil(candidate.confidence)
    }

    func testDecisionSelectsHighestScoreAndKeepsAlternate() throws {
        let english = candidate(
            language: .englishUS,
            text: "Where is the station?",
            confidence: 0.9,
            lowFraction: 0,
            languageProbability: 0.95
        )
        let spanish = candidate(
            language: .spanishSpain,
            text: "Guer is de stasion",
            confidence: 0.55,
            lowFraction: 0.4,
            languageProbability: 0.1
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [spanish, english]
        ))

        XCTAssertEqual(decision.selected.language, .englishUS)
        XCTAssertEqual(decision.alternate?.language, .spanishSpain)
        XCTAssertFalse(decision.needsReview)
    }

    func testDecisionFlagsShortCloseAndLowScoringUtterance() throws {
        let english = candidate(
            language: .englishUS,
            text: "Three",
            confidence: 0.55,
            lowFraction: 0.5,
            languageProbability: 0.7
        )
        let spanish = candidate(
            language: .spanishSpain,
            text: "Tri",
            confidence: 0.54,
            lowFraction: 0.5,
            languageProbability: 0.3
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [english, spanish]
        ))

        XCTAssertTrue(decision.reviewReasons.contains(.shortUtterance))
        XCTAssertTrue(decision.reviewReasons.contains(.lowScore))
        XCTAssertTrue(decision.reviewReasons.contains(.closeScores))
    }

    func testCompetingFrenchAndGermanFinalsRequireSpeakerChoice() throws {
        let pair = LanguagePair(traveler: .frenchFrance, local: .germanGermany)
        let french = candidate(language: pair.traveler, text: "Vous Esteban Hof",
                               confidence: 0.839, lowFraction: 0, languageProbability: 0.998)
        let german = candidate(language: pair.local, text: "Wo ist der Bahnhof?",
                               confidence: 0.771, lowFraction: 0, languageProbability: 1)
        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(candidates: [french, german], pair: pair))
        XCTAssertTrue(decision.requiresSpeakerChoice)
        XCTAssertTrue(decision.reviewReasons.contains(.competingFinals))
        let short = candidate(language: pair.traveler, text: "Hof",
                              confidence: 0.839, lowFraction: 0, languageProbability: 0.998)
        let weakAlternate = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(candidates: [german, short], pair: pair))
        XCTAssertFalse(weakAlternate.reviewReasons.contains(.competingFinals))
    }

    func testDecisionFlagsStrongTextLanguageDisagreement() throws {
        let english = candidate(
            language: .englishUS,
            text: "This has enough letters",
            confidence: 0.95,
            lowFraction: 0,
            languageProbability: 0.1
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [english]
        ))

        XCTAssertTrue(decision.reviewReasons.contains(.languageDisagreement))
    }

    func testDecisionMarksMissingFinalOnlyAlternateForReview() throws {
        let english = candidate(
            language: .englishUS,
            text: "Where is the train station?",
            confidence: 0.95,
            lowFraction: 0,
            languageProbability: 0.95
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [english]
        ))

        XCTAssertEqual(decision.selected.language, .englishUS)
        XCTAssertNil(decision.alternate)
        XCTAssertTrue(decision.reviewReasons.contains(.missingAlternate))
        XCTAssertTrue(decision.needsReview)
    }

    func testDevanagariProvidesStrongEvidenceOnlyForEnglishHindiPair() {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let text = "रेलवे स्टेशन कहाँ है"

        XCTAssertEqual(
            PairLanguageEvidencePolicy.constrainedProbability(
                base: 0.4,
                text: text,
                expected: .hindiIndia,
                pair: pair
            ),
            0.98
        )
        XCTAssertEqual(
            PairLanguageEvidencePolicy.constrainedProbability(
                base: 0.6,
                text: text,
                expected: .englishUS,
                pair: pair
            ),
            0.02
        )
    }

    func testHindiScriptEvidenceDoesNotGuessRomanizedHinglish() {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        XCTAssertEqual(
            PairLanguageEvidencePolicy.constrainedProbability(
                base: 0.35,
                text: "station kidhar hai",
                expected: .hindiIndia,
                pair: pair
            ),
            0.35
        )
    }

    func testHindiScriptEvidenceDoesNotAlterOtherLanguagePairs() {
        let pair = LanguagePair(traveler: .englishUS, local: .spanishSpain)
        XCTAssertEqual(
            PairLanguageEvidencePolicy.constrainedProbability(
                base: 0.45,
                text: "रेलवे स्टेशन कहाँ है",
                expected: .englishUS,
                pair: pair
            ),
            0.45
        )
    }

    func testEnglishHindiDecisionUsesDevanagariBeforeCrossModelConfidence() throws {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let english = candidate(
            language: .englishUS,
            text: "railway station kaha hai",
            confidence: 0.92,
            lowFraction: 0.02,
            languageProbability: 0.9
        )
        let hindi = candidate(
            language: .hindiIndia,
            text: "रेलवे स्टेशन कहाँ है",
            confidence: 0.68,
            lowFraction: 0.15,
            languageProbability: 0.98
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [english, hindi],
            pair: pair
        ))

        XCTAssertEqual(decision.selected.language, .hindiIndia)
        XCTAssertEqual(decision.alternate?.language, .englishUS)
        XCTAssertTrue(decision.needsReview)
    }

    func testEnglishHindiDecisionTreatsLatinOnlyOutputAsEnglish() throws {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let english = candidate(
            language: .englishUS,
            text: "where is the railway station",
            confidence: 0.7,
            lowFraction: 0.1,
            languageProbability: 0.9
        )
        let hindi = candidate(
            language: .hindiIndia,
            text: "where is the railway station",
            confidence: 0.9,
            lowFraction: 0,
            languageProbability: 0.6
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [hindi, english],
            pair: pair
        ))

        XCTAssertEqual(decision.selected.language, .englishUS)
        XCTAssertEqual(decision.alternate?.language, .hindiIndia)
        XCTAssertTrue(decision.needsReview)
    }

    func testEnglishHindiDecisionAlwaysRequiresReviewEvenWithClearScoreLead() throws {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let english = candidate(
            language: .englishUS,
            text: "where is the railway station",
            confidence: 0.99,
            lowFraction: 0,
            languageProbability: 0.99
        )
        let hindi = candidate(
            language: .hindiIndia,
            text: "वेयर इज़ द रेलवे स्टेशन",
            confidence: 0.4,
            lowFraction: 0.6,
            languageProbability: 0.98
        )

        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [english, hindi],
            pair: pair
        ))

        XCTAssertEqual(decision.selected.language, .englishUS)
        XCTAssertTrue(decision.reviewReasons.contains(.experimentalLanguagePair))
        XCTAssertTrue(decision.needsReview)
    }

    func testPhoneticallyPlausibleEnglishWithUncertainWordsDoesNotOverrideHindi() throws {
        let english = candidate(language: .englishUS, text: "Funny miss, but hey.", confidence: 0.67,
                                lowFraction: 0.10, languageProbability: 1)
        let hindi = candidate(language: .hindiIndia, text: "पानी मेज़ पर है", confidence: 0.5,
                              lowFraction: 1, languageProbability: 1)
        let pair = LanguagePair(traveler: .hindiIndia, local: .englishUS)
        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(candidates: [english, hindi], pair: pair))
        XCTAssertEqual(decision.selected.language, .hindiIndia)
        var selector = ContinuousDraftSelector()
        _ = selector.select(candidates: [english])
        let candidates = [english, hindi]
        let preference = PairLanguageEvidencePolicy.preferredLanguage(in: candidates)
        XCTAssertEqual(selector.select(candidates: candidates, preferredLanguage: preference)?.language, .englishUS)
        XCTAssertEqual(selector.select(candidates: candidates, preferredLanguage: preference)?.language, .hindiIndia)
    }

    func testMixedMajorityRoutesOneVerbatimTranscriptRegardlessOfSeatOrRecognizer() throws {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let examples: [(String, String, AppLanguage, AppLanguage)] = [
            ("मुझे कल Zoom पर client meeting करनी है।", "Client meeting.", .hindiIndia, .hindiIndia),
            ("Please bring मेरी किताब to the office tomorrow.", "Bring my book.", .hindiIndia, .englishUS),
            ("मुझे यह MacBook अभी चाहिए।", "MacBook.", .englishUS, .hindiIndia),
            ("kal mujhe meeting karni hai", "meeting", .hindiIndia, .hindiIndia)
        ]
        for (text, fragment, recognizer, expected) in examples {
            let mixed = candidate(language: recognizer, text: text, confidence: 0.50, lowFraction: 0.6, languageProbability: 0.5)
            let other = candidate(language: recognizer == .englishUS ? .hindiIndia : .englishUS, text: fragment,
                                  confidence: 0.98, lowFraction: 0, languageProbability: 0.99)
            for seats in [pair, pair.swapped] {
                let result = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(candidates: [other, mixed], pair: seats))
                XCTAssertEqual(result.selected.language, expected, text)
                XCTAssertEqual(result.selected.text, text)
                XCTAssertFalse(result.requiresSpeakerChoice)
                var selector = ContinuousDraftSelector()
                XCTAssertEqual(selector.select(candidates: [mixed, other], pair: seats)?.text, text)
            }
        }
    }

    func testEnglishSentenceWithJoinedHindiPhraseKeepsEnglishSpeaker() throws {
        let english = candidate(language: .englishUS, text: "Please tell me, Kayahua, before the meeting.",
                                confidence: 0.65, lowFraction: 0.3, languageProbability: 1)
        for (text, expected) in [("प्लीज़ में क्या हुआ फॉर थे मीटिंग", "Please tell me, क्या हुआ, before the meeting."),
                                 ("खाया हुआ थे", english.text)] {
            let hindi = candidate(language: .hindiIndia, text: text, confidence: 0.9, lowFraction: 0, languageProbability: 1)
            let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
                candidates: [hindi, english], pair: .init(traveler: .hindiIndia, local: .englishUS)))
            XCTAssertEqual(decision.selected.text, expected)
            XCTAssertEqual(decision.selected.language, .englishUS)
        }
    }

    func testEnglishSpellingWithOneAnchorAndMissingTimings() throws {
        let english = candidate(language: .englishUS, text: "Mera printer, Raj, Kam, Nahi, Kar, Raha, Hai.",
                                confidence: 0.6, lowFraction: 0.3, languageProbability: 1)
        let hindi = candidate(language: .hindiIndia, text: "मेरा प्रिंटर आज काम नहीं कर रहा है", confidence: 0.8,
                             lowFraction: 0.1, languageProbability: 1)
        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(
            candidates: [english, hindi], pair: .init(traveler: .hindiIndia, local: .englishUS)))
        XCTAssertEqual(decision.selected.text, "मेरा printer आज काम नहीं कर रहा है")
    }

    func testMixedSpanishTurnKeepsEnglishEvenWhenAnotherRecognizerScoresHigher() throws {
        let text = "Mañana tengo una meeting con el equipo."
        let spanish = candidate(language: .spanishSpain, text: text, confidence: 0.72, lowFraction: 0.1, languageProbability: 0.98)
        for partner in [AppLanguage.englishUS, .frenchFrance] {
            let other = candidate(language: partner, text: "Meeting.", confidence: 0.96, lowFraction: 0, languageProbability: 0.99)
            let pair = LanguagePair(traveler: partner, local: .spanishSpain)
            let result = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(candidates: [spanish, other], pair: pair))
            XCTAssertEqual(result.selected.language, .spanishSpain)
            XCTAssertEqual(result.selected.text, text)
            XCTAssertFalse(result.requiresSpeakerChoice)
        }
    }

    func testLatinFragmentInJapaneseAlternateDoesNotOverturnGermanSpeech() throws {
        let german = candidate(language: .germanGermany, text: "Der Zug fährt um 9:00 Uhr ab, nicht um zehn.",
                               confidence: 0.96, lowFraction: 0, languageProbability: 1)
        let japanese = candidate(language: .japaneseJapan, text: "で 8つ億フェスオインpiten。",
                                 confidence: 0.5, lowFraction: 0.3, languageProbability: 1)
        XCTAssertNil(MixedLanguageTurn.reading([german, japanese], pair: .init(traveler: .germanGermany, local: .japaneseJapan)))
    }

    func testWeakPhoneticEnglishCannotOverturnACompleteItalianTurn() {
        let italian = candidate(language: .italianItaly, text: "Il treno parte alle nove, non ha 10.", confidence: 0.88,
                                lowFraction: 0, languageProbability: 1)
        let english = candidate(language: .englishUS, text: "He'll try no party el nove, no nale diece.",
                                confidence: 0.31, lowFraction: 0.8, languageProbability: 0.87)
        XCTAssertNil(MixedLanguageTurn.reading([english, italian], pair: .init(traveler: .englishUS, local: .italianItaly)))
    }

    func testMixedEvidenceRequiresAMajorityAndKeepsUncorroboratedWords() throws {
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let balanced = candidate(language: .hindiIndia, text: "कल meeting 10:30", confidence: 0.7, lowFraction: 0.2, languageProbability: 0.5)
        XCTAssertNil(MixedLanguageTurn.reading([balanced], pair: pair))
        let hindi = candidate(language: .hindiIndia, text: "मुझे मेरा लैपटॉप चाहिए", confidence: 0.7, lowFraction: 0.1, languageProbability: 1)
        XCTAssertNil(MixedLanguageTurn.reading([hindi], pair: pair))
        let phonetic = candidate(language: .hindiIndia, text: "वेयर इज़ द office प्लीज़", confidence: 0.5, lowFraction: 1, languageProbability: 1)
        let english = candidate(language: .englishUS, text: "Where is the office please?", confidence: 0.99, lowFraction: 0, languageProbability: 1)
        XCTAssertNil(MixedLanguageTurn.reading([phonetic, english], pair: pair))
    }

    func testHindiSpanishSpeakerChoiceDoesNotCompareUnreportedDictationConfidence() throws {
        let pair = LanguagePair(traveler: .spanishSpain, local: .hindiIndia)
        let hindi = try XCTUnwrap(ContinuousLanguageDecisionPolicy.makeCandidate(
            language: .hindiIndia, transcript: Transcript(text: "रेलवे स्टेशन कहाँ है", isFinal: true,
                                                          confidence: nil, lowConfidenceFraction: 1),
            constrainedLanguageProbability: 1))
        let weakSpanish = candidate(language: .spanishSpain, text: "Relvistation, caja G.",
                                    confidence: 0.56, lowFraction: 0, languageProbability: 1)
        let strongSpanish = candidate(language: .spanishSpain, text: "¿Dónde está la estación de tren?",
                                      confidence: 0.98, lowFraction: 0, languageProbability: 1)
        XCTAssertGreaterThan(weakSpanish.score, hindi.score)
        XCTAssertEqual(ContinuousLanguageDecisionPolicy.decide(candidates: [weakSpanish, hindi], pair: pair)?.selected.language,
                       .hindiIndia)
        XCTAssertEqual(ContinuousLanguageDecisionPolicy.decide(candidates: [strongSpanish, hindi], pair: pair)?.selected.language,
                       .spanishSpain)
        var drafts = ContinuousDraftSelector()
        XCTAssertEqual(drafts.select(candidates: [weakSpanish, hindi], pair: pair)?.language, .hindiIndia)
    }

    func testShortFrenchFragmentDoesNotBeatFullHindiReading() {
        let pair = LanguagePair(traveler: .hindiIndia, local: .frenchFrance)
        let hindi = candidate(language: .hindiIndia, text: "धूप कि किस्मत € है", confidence: 0.5,
                              lowFraction: 1, languageProbability: 1)
        let french = candidate(language: .frenchFrance, text: "Donc", confidence: 0.86,
                               lowFraction: 0, languageProbability: 1)
        XCTAssertEqual(ContinuousLanguageDecisionPolicy.decide(candidates: [hindi, french], pair: pair)?.selected.language,
                       .hindiIndia)
    }

    func testWeakHindiAndEuropeanReadingsRequireSpeakerConfirmation() {
        let pair = LanguagePair(traveler: .frenchFrance, local: .hindiIndia)
        let hindi = candidate(language: .hindiIndia, text: "कहाँ", confidence: 0.5,
                              lowFraction: 1, languageProbability: 1)
        let french = candidate(language: .frenchFrance, text: "Railway station over there",
                               confidence: 0.85, lowFraction: 0, languageProbability: 1)
        XCTAssertEqual(ContinuousLanguageDecisionPolicy.decide(candidates: [hindi, french], pair: pair)?.requiresSpeakerChoice,
                       true)
    }

    func testMixedHindiKeepsSisterWhenEnglishRecognizerCorroboratesIt() {
        let pair = LanguagePair(traveler: .hindiIndia, local: .englishUS)
        let hindi = candidate(language: .hindiIndia, text: "मेरी सिस्टर कल आएगी।", confidence: 0.8,
                              lowFraction: 0.1, languageProbability: 1)
        let english = candidate(language: .englishUS, text: "sister", confidence: 0.9,
                                 lowFraction: 0, languageProbability: 0.99)
        XCTAssertNil(MixedLanguageTurn.reading([hindi], pair: pair))
        XCTAssertEqual(MixedLanguageTurn.reading([hindi, english], pair: pair)?.text, "मेरी sister कल आएगी।")
    }

    func testEnglishSpellingRecoveryRequiresAgreementInTheSameAudioInterval() throws {
        let pair = LanguagePair(traveler: .hindiIndia, local: .englishUS)
        var hindi = candidate(language: .hindiIndia, text: "हमें अभी ब्रेकफास्ट चाहिए।", confidence: 0.5, lowFraction: 1, languageProbability: 1)
        var english = candidate(language: .englishUS, text: "breakfast", confidence: 0.9, lowFraction: 0, languageProbability: 0.99)
        hindi.timedWords = [.init(text: "ब्रेकफास्ट", range: range(start: 1, duration: 0.5))]
        english.timedWords = [.init(text: "breakfast", range: range(start: 2, duration: 0.5))]
        XCTAssertNil(MixedLanguageTurn.reading([hindi, english], pair: pair))
        english.timedWords = [.init(text: "breakfast", range: range(start: 1.05, duration: 0.45))]
        XCTAssertEqual(MixedLanguageTurn.reading([hindi, english], pair: pair)?.text, "हमें अभी breakfast चाहिए।")
    }

    func testPunctuationAloneCannotWinOrBecomeAnAlternate() throws {
        let punctuation = candidate(language: .englishUS, text: "...", confidence: 0.99,
                                    lowFraction: 0, languageProbability: 1)
        let spoken = candidate(language: .hindiIndia, text: "हाँ", confidence: 0.5,
                               lowFraction: 0, languageProbability: 1)
        let pair = LanguagePair(traveler: .hindiIndia, local: .englishUS)
        let decision = try XCTUnwrap(ContinuousLanguageDecisionPolicy.decide(candidates: [punctuation, spoken], pair: pair))
        XCTAssertEqual(decision.selected.language, .hindiIndia)
        XCTAssertNil(decision.alternate)
        XCTAssertNil(ContinuousLanguageDecisionPolicy.decide(candidates: [punctuation], pair: pair))
    }

    func testFinalizationProgressRequiresEveryCompanionThroughTarget() {
        var progress = ContinuousFinalizationProgress()
        let target = CMTime(seconds: 3, preferredTimescale: 16_000)

        progress.record(
            CMTime(seconds: 3, preferredTimescale: 16_000),
            for: .englishUS
        )
        XCTAssertFalse(progress.includes(
            [.englishUS, .spanishSpain],
            through: target
        ))

        progress.record(
            CMTime(seconds: 2.9, preferredTimescale: 16_000),
            for: .spanishSpain
        )
        XCTAssertFalse(progress.includes(
            [.englishUS, .spanishSpain],
            through: target
        ))

        progress.record(
            CMTime(seconds: 3.1, preferredTimescale: 16_000),
            for: .spanishSpain
        )
        XCTAssertTrue(progress.includes(
            [.englishUS, .spanishSpain],
            through: target
        ))
    }

    func testFinalDrainAcceptsOneRecognizerWhenAlternateStaysSilent() {
        XCTAssertTrue(AppleContinuousSpeechRecognizer.shouldAcceptFinalizedCandidates(
            allModulesDrained: false,
            candidateCount: 1
        ))
        XCTAssertTrue(AppleContinuousSpeechRecognizer.shouldAcceptFinalizedCandidates(
            allModulesDrained: true,
            candidateCount: 0
        ))
        XCTAssertFalse(AppleContinuousSpeechRecognizer.shouldAcceptFinalizedCandidates(
            allModulesDrained: false,
            candidateCount: 0
        ))
    }

    func testFinalizableRangeCapsVadEndAtDeliveredAudio() throws {
        let requested = range(start: 1, duration: 2)
        let delivered = CMTime(seconds: 2.75, preferredTimescale: 16_000)

        let capped = try XCTUnwrap(
            ContinuousRecognitionTimingPolicy.finalizableRange(
                requested: requested,
                deliveredThrough: delivered
            )
        )

        XCTAssertEqual(capped.start.seconds, 1, accuracy: 0.000_001)
        XCTAssertEqual(CMTimeRangeGetEnd(capped).seconds, 2.75, accuracy: 0.000_001)
        XCTAssertNil(ContinuousRecognitionTimingPolicy.finalizableRange(
            requested: requested,
            deliveredThrough: requested.start
        ))
    }

    func testDraftRequiresTwoConsecutiveLeadsBeforeSwitchingLanguage() throws {
        var selector = ContinuousDraftSelector()
        let initialEnglish = candidate(
            language: .englishUS,
            text: "English draft",
            confidence: 0.8,
            lowFraction: 0,
            languageProbability: 0.8
        )
        let weakSpanish = candidate(
            language: .spanishSpain,
            text: "Spanish draft",
            confidence: 0.6,
            lowFraction: 0.2,
            languageProbability: 0.2
        )
        let strongSpanish = candidate(
            language: .spanishSpain,
            text: "Borrador en español",
            confidence: 0.95,
            lowFraction: 0,
            languageProbability: 0.95
        )

        XCTAssertEqual(
            selector.select(candidates: [initialEnglish, weakSpanish])?.language,
            .englishUS
        )
        XCTAssertEqual(
            selector.select(candidates: [initialEnglish, strongSpanish])?.language,
            .englishUS
        )
        XCTAssertEqual(
            selector.select(candidates: [initialEnglish, strongSpanish])?.language,
            .spanishSpain
        )
    }

    func testAccumulatorReplacesVolatileRangeAndBuildsWeightedTranscript() throws {
        var accumulator = ContinuousRecognitionAccumulator()
        let first = range(start: 1, duration: 1)
        let second = range(start: 2.1, duration: 1)
        XCTAssertTrue(accumulator.apply(
            range: first,
            text: "stale",
            isFinal: false,
            confidence: 0.2,
            lowConfidenceFraction: 0.8
        ))
        XCTAssertTrue(accumulator.apply(
            range: first,
            text: "hello",
            isFinal: true,
            confidence: 0.8,
            lowConfidenceFraction: 0.2
        ))
        XCTAssertTrue(accumulator.apply(
            range: second,
            text: "world",
            isFinal: true,
            confidence: 1,
            lowConfidenceFraction: 0
        ))

        let transcript = try XCTUnwrap(accumulator.transcript())

        XCTAssertEqual(transcript.text, "hello world")
        XCTAssertTrue(transcript.isFinal)
        XCTAssertEqual(transcript.confidence ?? 0, 0.9, accuracy: 0.000_001)
        XCTAssertEqual(transcript.lowConfidenceFraction, 0.1, accuracy: 0.000_001)
    }

    func testAccumulatorFiltersAndDiscardsCompletedRanges() throws {
        var accumulator = ContinuousRecognitionAccumulator()
        XCTAssertTrue(accumulator.apply(
            range: range(start: 0, duration: 1),
            text: "old",
            isFinal: true,
            confidence: 1,
            lowConfidenceFraction: 0
        ))
        XCTAssertTrue(accumulator.apply(
            range: range(start: 2, duration: 1),
            text: "current",
            isFinal: false,
            confidence: 0.8,
            lowConfidenceFraction: 0.1
        ))

        XCTAssertEqual(
            accumulator.transcript(in: range(start: 1.5, duration: 2))?.text,
            "current"
        )
        accumulator.discard(before: CMTime(seconds: 1.1, preferredTimescale: 1_000))
        XCTAssertEqual(accumulator.transcript()?.text, "current")
    }

    func testCrossingWordBelongsToOnlyTheTurnContainingItsMidpoint() {
        var word = AttributedString("puente")
        word[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] = range(start: 0.6, duration: 0.5)
        var accumulator = ContinuousRecognitionAccumulator()
        accumulator.apply(range: range(start: 0.6, duration: 0.5), text: "puente", isFinal: true,
                          confidence: 0.95, lowConfidenceFraction: 0, timedText: word)
        XCTAssertEqual(accumulator.transcript(in: range(start: 0, duration: 1))?.text, "puente")
        XCTAssertNil(accumulator.transcript(in: range(start: 1, duration: 1)))
    }

    func testBoundarySplitsTimedWordsAndKeepsBufferedReply() {
        var accumulator = ContinuousRecognitionAccumulator()
        var lastWord = AttributedString("thanks")
        lastWord[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] = range(start: 0, duration: 1)
        var reply = AttributedString("hola")
        reply[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] = range(start: 1, duration: 0.5)
        let words = lastWord + AttributedString(" ") + reply
        accumulator.apply(range: range(start: 0, duration: 1.5), text: "thanks hola", isFinal: false,
                          confidence: 0.9, lowConfidenceFraction: 0, timedText: words)
        accumulator.apply(range: range(start: 1.5, duration: 0.5), text: "amiga", isFinal: false,
                          confidence: 0.9, lowConfidenceFraction: 0, timedText: AttributedString("amiga"))
        let firstTurn = range(start: 0, duration: 1)
        XCTAssertEqual(accumulator.transcript(in: firstTurn)?.text, "thanks")
        accumulator.retireLiveDraft(through: firstTurn.end)
        XCTAssertEqual(accumulator.transcript()?.text, "hola amiga")
    }

    func testAdjacentIsolatedTurnsSplitTheSamePCMBufferWithoutLeakingAudio() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32))
        buffer.frameLength = 32
        for i in 0..<32 { buffer.floatChannelData![0][i] = Float(i) }
        var audio = TurnSpeechAudio()
        let start = CMTime(value: 48_000, timescale: 16_000)
        let split = start + CMTime(value: 12, timescale: 16_000)
        let end = start + CMTime(value: 32, timescale: 16_000)
        audio.append(buffer, through: end, speechStart: start)
        let first = CMTimeRange(start: start, end: split)
        let second = CMTimeRange(start: split, end: end)
        func samples(_ turn: CMTimeRange) throws -> [Float] {
            try audio.take(turn).compactMap { try $0.samples(in: turn) }.flatMap { part in
                Array(UnsafeBufferPointer(start: part.floatChannelData![0], count: Int(part.frameLength)))
            }
        }
        XCTAssertEqual(try samples(first), (0..<12).map(Float.init))
        XCTAssertEqual(try samples(second), (12..<32).map(Float.init))
        XCTAssertTrue(audio.take(first).isEmpty)
    }

    @MainActor
    func testQueuedHindiAndEnglishTurnsUseSeparateSpeechContextsOnDevice() async throws {
        let results = try await recognizeQueuedRecordings(["SpokenHindiDestination", "SpokenTurn"])
        XCTAssertEqual(results[0].selected.language, .hindiIndia)
        XCTAssertTrue(results[0].selected.text.contains("जयपुर"))
        XCTAssertEqual(results[1].selected.language, .englishUS)
        XCTAssertFalse(results[1].selected.text.isEmpty)
    }

    @MainActor
    func testRecordedHindiTurnsKeepEmbeddedEnglishOnDevice() async throws {
        let names = ["MixedHindiOffice", "MixedHindiLaptop", "MixedHindiPrinter", "MixedHindiBreakfast", "MixedEnglishQuestion"]
        let results = try await recognizeQueuedRecordings(names)
        for (result, words) in zip(results, [["office", "meeting"], ["laptop"], ["printer"]]) {
            XCTAssertEqual(result.selected.language, .hindiIndia)
            XCTAssertNotNil(result.selected.text.range(of: #"\p{Devanagari}"#, options: .regularExpression))
            for word in words {
                XCTAssertTrue(result.selected.text.localizedCaseInsensitiveContains(word),
                              "Expected \(word) in fixture. Selected: \(result.selected.text). Alternate: \(result.alternate?.text ?? "")")
            }
        }
        // Both Apple models can mishear “breakfast”; the surrounding clause still belongs to the Hindi speaker.
        XCTAssertEqual(results[3].selected.language, .hindiIndia)
        XCTAssertTrue(results[3].selected.text.contains("करना"))
        XCTAssertEqual(results[4].selected.language, .englishUS,
                       "Selected: \(results[4].selected.text). Alternate: \(results[4].alternate?.text ?? "")")
        XCTAssertTrue(results[4].selected.text.localizedCaseInsensitiveContains("meeting"), results[4].selected.text)
    }

    @MainActor
    private func recognizeQueuedRecordings(_ names: [String]) async throws -> [LanguageDecision] {
#if targetEnvironment(simulator)
        throw XCTSkip("Requires installed English and Hindi speech models on an iPhone.")
#else
        let pair = LanguagePair(traveler: .englishUS, local: .hindiIndia)
        let availability = await AppleSpeechRecognitionEngine().continuousAssetReadiness(pair: pair)
        try XCTSkipUnless(ContinuousModePolicy.supports(pair) && availability == .ready, "English and Hindi models required.")
        let recognizer = AppleContinuousSpeechRecognizer()
        recognizer.observeFixtureDiagnostic = { event, data in
            if event == "turnFinal" {
                print("Recorded fixture final [\(data["locale", default: ""])]: \(data["text", default: ""])")
            }
        }
        defer { recognizer.stop() }
        try await recognizer.start(pair: pair, onDraft: { _ in }, onFailure: { XCTFail($0.localizedDescription) })
        var time = CMTime.zero
        var ranges: [CMTimeRange] = []
        for name in names {
            let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "wav"))
            let file = try AVAudioFile(forReading: url)
            let start = time
            recognizer.beginUtterance(at: start)
            while file.framePosition < file.length {
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024))
                try file.read(into: buffer)
                let rate = CMTimeScale(file.processingFormat.sampleRate.rounded())
                let stamp = AVAudioTime(sampleTime: CMTimeConvertScale(time, timescale: rate, method: .default).value,
                                        atRate: file.processingFormat.sampleRate)
                try recognizer.append(buffer, at: stamp)
                time = time + CMTime(value: Int64(buffer.frameLength), timescale: rate)
            }
            let turn = CMTimeRange(start: start, end: time)
            ranges.append(turn)
            _ = recognizer.takeDraft(in: turn) { _ in }
        }
        _ = try recognizer.finishInput()
        var results: [LanguageDecision] = []
        for range in ranges { results.append(try await recognizer.finalizeUtterance(in: range)) }
        return results
#endif
    }

    func testAccumulatorTreatsEmptyPointRevisionAsRetraction() {
        var accumulator = ContinuousRecognitionAccumulator()
        XCTAssertTrue(accumulator.apply(
            range: range(start: 1, duration: 2),
            text: "volatile words",
            isFinal: false,
            confidence: 0.7,
            lowConfidenceFraction: 0.2
        ))

        XCTAssertTrue(accumulator.apply(
            range: range(start: 1.5, duration: 0),
            text: "",
            isFinal: false,
            confidence: nil,
            lowConfidenceFraction: 1
        ))

        XCTAssertNil(accumulator.transcript())
    }

    private func candidate(
        language: AppLanguage,
        text: String,
        confidence: Double,
        lowFraction: Double,
        languageProbability: Double
    ) -> RecognitionCandidate {
        ContinuousLanguageDecisionPolicy.makeCandidate(
            language: language,
            transcript: Transcript(
                text: text,
                isFinal: true,
                confidence: confidence,
                lowConfidenceFraction: lowFraction
            ),
            constrainedLanguageProbability: languageProbability
        )!
    }

    private func range(start: Double, duration: Double) -> CMTimeRange {
        CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 1_000),
            duration: CMTime(seconds: duration, preferredTimescale: 1_000)
        )
    }
}
