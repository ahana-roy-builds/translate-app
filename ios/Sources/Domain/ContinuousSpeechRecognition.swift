import AVFoundation
import CoreMedia
import Foundation
import NaturalLanguage
import Speech

enum LanguageReviewReason: String, CaseIterable, Equatable, Hashable, Sendable {
    case shortUtterance
    case lowScore
    case closeScores
    case languageDisagreement
    case missingAlternate
    case experimentalLanguagePair
    case conflictingSpeakerEvidence
    case competingFinals
}

struct TimedSpeechWord: Equatable, Sendable {
    let text: String
    let range: CMTimeRange
}

struct RecognitionCandidate: Equatable, Sendable {
    let language: AppLanguage
    let text: String
    let isFinal: Bool
    let confidence: Double?
    let lowConfidenceFraction: Double
    let constrainedLanguageProbability: Double?
    let score: Double
    var timedWords: [TimedSpeechWord] = []
}

struct LanguageDecision: Equatable, Sendable {
    let selected: RecognitionCandidate
    let alternate: RecognitionCandidate?
    let reviewReasons: Set<LanguageReviewReason>

    var needsReview: Bool { !reviewReasons.isEmpty }
    var requiresSpeakerChoice: Bool {
        reviewReasons.contains(.conflictingSpeakerEvidence) || reviewReasons.contains(.competingFinals)
    }
}

struct ContinuousDraft: Equatable, Sendable {
    let language: AppLanguage
    let text: String
    let confidence: Double?
    let score: Double
}

@MainActor
protocol ContinuousSpeechRecognizing: AnyObject {
    func start(
        pair: LanguagePair,
        onDraft: @escaping @MainActor (ContinuousDraft?) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) async throws
    func append(_ buffer: AVAudioPCMBuffer, at audioTime: AVAudioTime?) throws
    func beginUtterance(at start: CMTime)
    func takeDraft(in range: CMTimeRange, onRevision: @escaping @MainActor (ContinuousDraft?) -> Void) -> ContinuousDraft?
    func finishInput() throws -> CMTime?
    func finalizeUtterance(in range: CMTimeRange) async throws -> LanguageDecision
    func cancelAnalysis(before time: CMTime)
    func stop()
}

struct ContinuousFinalizationProgress {
    private(set) var times: [AppLanguage: CMTime] = [:]

    mutating func record(_ time: CMTime, for language: AppLanguage) {
        guard time.isValid, time.isNumeric || time.isPositiveInfinity else { return }
        if let current = times[language], CMTimeCompare(current, time) >= 0 {
            return
        }
        times[language] = time
    }

    func includes(
        _ languages: [AppLanguage],
        through target: CMTime
    ) -> Bool {
        guard target.isValid, target.isNumeric else { return false }
        return languages.allSatisfy { language in
            guard let time = times[language] else { return false }
            return CMTimeCompare(time, target) >= 0
        }
    }
}

enum ContinuousRecognitionTimingPolicy {
    static func finalizableRange(
        requested: CMTimeRange,
        deliveredThrough: CMTime?
    ) -> CMTimeRange? {
        let requestedStart = requested.start
        let requestedEnd = CMTimeRangeGetEnd(requested)
        guard requestedStart.isValid,
              requestedStart.isNumeric,
              requestedEnd.isValid,
              requestedEnd.isNumeric,
              let deliveredThrough,
              deliveredThrough.isValid,
              deliveredThrough.isNumeric else {
            return nil
        }
        let cappedEnd = CMTimeCompare(requestedEnd, deliveredThrough) <= 0
            ? requestedEnd
            : deliveredThrough
        guard CMTimeCompare(cappedEnd, requestedStart) > 0 else { return nil }
        return CMTimeRange(start: requestedStart, end: cappedEnd)
    }
}

struct ContinuousRecognitionSegment {
    let range: CMTimeRange
    let text: String
    let isFinal: Bool
    let confidence: Double?
    let lowConfidenceFraction: Double
    let timedText: AttributedString?

    /// Use the midpoint so a word crossing adjacent intervals belongs to exactly one. Preserve spaces and
    /// punctuation between timed runs, which Apple can return without timing.
    func clipped(to interval: CMTimeRange) -> Self? {
        guard let timedText else { return self }
        let start = CMTimeMaximum(range.start, interval.start)
        let end = CMTimeMinimum(range.end, interval.end)
        guard start < end else { return nil }
        if start == range.start && end == range.end { return self }

        let included = timedText.runs.compactMap { run -> Range<AttributedString.Index>? in
            guard let time = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else { return nil }
            let midpoint = time.start + CMTimeMultiplyByRatio(time.duration, multiplier: 1, divisor: 2)
            guard midpoint >= start, midpoint < end else { return nil }
            return run.range
        }
        guard let first = included.first, let last = included.last else { return nil }
        let words = AttributedString(timedText[first.lowerBound..<last.upperBound])
        return Self(range: CMTimeRange(start: start, end: end), text: String(words.characters),
                    isFinal: isFinal, confidence: confidence, lowConfidenceFraction: lowConfidenceFraction,
                    timedText: words)
    }
}

/// Applies volatile transcript revisions and produces a bounded snapshot for an
/// utterance time range.
struct ContinuousRecognitionAccumulator {
    private(set) var segments: [ContinuousRecognitionSegment] = []

    @discardableResult
    mutating func apply(
        range: CMTimeRange,
        text: String,
        isFinal: Bool,
        confidence: Double?,
        lowConfidenceFraction: Double,
        timedText: AttributedString? = nil
    ) -> Bool {
        segments.removeAll { Self.overlaps($0.range, range) }

        let replacement = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !replacement.isEmpty else { return true }
        guard segments.count < ConversationContentPolicy.maximumSpeechSegments else { return false }
        segments.append(ContinuousRecognitionSegment(
            range: range,
            text: replacement,
            isFinal: isFinal,
            confidence: confidence,
            lowConfidenceFraction: ContinuousLanguageDecisionPolicy.clamp(lowConfidenceFraction),
            timedText: timedText
        ))
        segments.sort { CMTimeCompare($0.range.start, $1.range.start) < 0 }
        return true
    }

    func transcript(in range: CMTimeRange? = nil) -> Transcript? {
        let included = range.map { requested in
            segments.filter { Self.overlaps($0.range, requested) }.compactMap { $0.clipped(to: requested) }
        } ?? segments
        guard !included.isEmpty else { return nil }

        let text = included
            .map(\.text)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let characterCount = included.reduce(0) { $0 + $1.text.count }
        guard characterCount > 0 else { return nil }
        let hasMissingConfidence = included.contains { $0.confidence == nil }
        let confidence: Double? = hasMissingConfidence ? nil : included.reduce(0) { partial, segment in
            partial + ContinuousLanguageDecisionPolicy.clamp(segment.confidence ?? 0)
                * Double(segment.text.count)
        } / Double(characterCount)
        let lowConfidenceFraction = included.reduce(0) { partial, segment in
            partial + segment.lowConfidenceFraction * Double(segment.text.count)
        } / Double(characterCount)

        return Transcript(
            text: text,
            isFinal: included.allSatisfy(\.isFinal),
            confidence: confidence,
            lowConfidenceFraction: lowConfidenceFraction
        )
    }

    func timedWords(in interval: CMTimeRange? = nil) -> [TimedSpeechWord] {
        var words: [TimedSpeechWord] = []
        for segment in segments {
            guard let text = segment.timedText else { continue }
            for run in text.runs {
                guard let time = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self],
                      time.isValid, !time.isEmpty else { continue }
                let midpoint = time.start + CMTimeMultiplyByRatio(time.duration, multiplier: 1, divisor: 2)
                if let interval, midpoint < interval.start || midpoint >= interval.end { continue }
                let word = String(text[run.range].characters)
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if !word.isEmpty && word.allSatisfy({ $0.isLetter }) {
                    words.append(TimedSpeechWord(text: word, range: time))
                }
            }
        }
        return words
    }

    mutating func discard(before time: CMTime) {
        let cutoff = CMTimeGetSeconds(time)
        guard cutoff.isFinite else { return }
        segments.removeAll { segment in
            let end = CMTimeGetSeconds(CMTimeRangeGetEnd(segment.range))
            return end.isFinite && end <= cutoff + Self.timeTolerance
        }
    }

    mutating func retireLiveDraft(through boundary: CMTime) {
        segments = segments.compactMap { segment in
            if segment.range.start >= boundary { return segment }
            guard segment.range.end > boundary else { return nil }
            return segment.clipped(to: CMTimeRange(start: boundary, end: segment.range.end))
        }
    }

    private static let timeTolerance = 0.01

    private static func overlaps(_ lhs: CMTimeRange, _ rhs: CMTimeRange) -> Bool {
        let lhsStart = CMTimeGetSeconds(lhs.start)
        let lhsEnd = CMTimeGetSeconds(CMTimeRangeGetEnd(lhs))
        let rhsStart = CMTimeGetSeconds(rhs.start)
        let rhsEnd = CMTimeGetSeconds(CMTimeRangeGetEnd(rhs))
        guard lhsStart.isFinite, lhsEnd.isFinite, rhsStart.isFinite, rhsEnd.isFinite else {
            return false
        }
        let overlapStart = max(lhsStart, rhsStart)
        let overlapEnd = min(lhsEnd, rhsEnd)
        let rhsIsPoint = rhsEnd - rhsStart < timeTolerance
        let lhsIsPoint = lhsEnd - lhsStart < timeTolerance
        return overlapEnd - overlapStart >= timeTolerance
            || abs(lhsStart - rhsStart) < timeTolerance
            || (rhsIsPoint && rhsStart >= lhsStart - timeTolerance && rhsStart <= lhsEnd + timeTolerance)
            || (lhsIsPoint && lhsStart >= rhsStart - timeTolerance && lhsStart <= rhsEnd + timeTolerance)
    }
}

enum ContinuousLanguageDecisionPolicy {
    static let minimumScore = 0.65
    static let minimumWinnerMargin = 0.08
    static let minimumAlphabeticCharacters = 12
    static let strongDisagreementProbability = 0.25

    static func makeCandidate(
        language: AppLanguage,
        transcript: Transcript,
        constrainedLanguageProbability: Double?,
        timedWords: [TimedSpeechWord] = []
    ) -> RecognitionCandidate? {
        let text = transcript.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let confidence = clamp(transcript.confidence ?? 0.5)
        let lowConfidenceFraction = clamp(transcript.lowConfidenceFraction)
        let languageProbability = clamp(constrainedLanguageProbability ?? 0.5)
        let score = 0.70 * confidence
            + 0.20 * (1 - lowConfidenceFraction)
            + 0.10 * languageProbability
        return RecognitionCandidate(
            language: language,
            text: text,
            isFinal: transcript.isFinal,
            confidence: transcript.confidence.map(clamp),
            lowConfidenceFraction: lowConfidenceFraction,
            constrainedLanguageProbability: constrainedLanguageProbability.map(clamp),
            score: score,
            timedWords: timedWords
        )
    }

    static func decide(
        candidates: [RecognitionCandidate],
        pair: LanguagePair? = nil
    ) -> LanguageDecision? {
        let isEnglishHindi = pair?.isEnglishHindi == true
        let isOtherHindiPair = pair?.includesHindi == true && !isEnglishHindi
        let eligible = candidates.filter { candidate in
            candidate.text.contains { $0.isLetter || $0.isNumber }
        }
        let mixed = pair.flatMap { MixedLanguageTurn.reading(eligible, pair: $0) }
        let preferredLanguage = mixed?.language ?? pair.flatMap { PairLanguageEvidencePolicy.preferredLanguage(in: eligible, pair: $0) }
        let ranked = eligible.sorted {
            if let preferredLanguage, $0.language != $1.language {
                return $0.language == preferredLanguage
            }
            if abs($0.score - $1.score) > .ulpOfOne { return $0.score > $1.score }
            return $0.language.rawValue < $1.language.rawValue
        }
        guard let selected = mixed ?? ranked.first else { return nil }
        let alternate = ranked.first { $0.language != selected.language }
        var reasons = Set<LanguageReviewReason>()

        if selected.text.filter(\.isLetter).count < minimumAlphabeticCharacters {
            reasons.insert(.shortUtterance)
        }
        if selected.score < minimumScore {
            reasons.insert(.lowScore)
        }
        if let alternate, selected.score - alternate.score < minimumWinnerMargin {
            reasons.insert(.closeScores)
            // Both recognizers can turn the same sounds into plausible but different
            // sentences in their own languages. Re-decoding just one side would
            // discard that competing evidence.
            if mixed == nil, pair != nil, !isEnglishHindi, selected.language != alternate.language,
               [selected, alternate].allSatisfy({ candidate in
                   candidate.isFinal && candidate.score >= minimumScore
                       && (candidate.constrainedLanguageProbability ?? 0) >= 0.8
                       && candidate.text.filter(\.isLetter).count >= minimumAlphabeticCharacters
               }) {
                reasons.insert(.competingFinals)
            }
        }
        if alternate == nil {
            reasons.insert(.missingAlternate)
        } else if isOtherHindiPair && preferredLanguage == nil {
            reasons.insert(.competingFinals)
        }
        if let probability = selected.constrainedLanguageProbability,
           probability < strongDisagreementProbability {
            reasons.insert(.languageDisagreement)
        }
        if mixed == nil, let pair, !isEnglishHindi, contradictsSpokenLanguage(selected, in: pair) {
            reasons.insert(.conflictingSpeakerEvidence)
        }
        if isEnglishHindi {
            // SpeechTranscriber and DictationTranscriber confidence values are
            // not calibrated against each other. Keep every beta decision
            // reviewable until physical-corpus evidence establishes a safe
            // automatic threshold.
            reasons.insert(.experimentalLanguagePair)
        }
        return LanguageDecision(selected: selected, alternate: alternate, reviewReasons: reasons)
    }

    /// A recognizer can output fluent words in the other participant's language.
    /// A named place, a price or a short acknowledgement alone is weak evidence.
    private static func contradictsSpokenLanguage(_ candidate: RecognitionCandidate, in pair: LanguagePair) -> Bool {
        guard candidate.text.filter(\.isLetter).count >= 8 else { return false }
        let other = candidate.language == pair.traveler ? pair.local : pair.traveler
        guard let code = other.locale.language.languageCode?.identifier else { return false }
        let identifier = NLLanguageRecognizer()
        identifier.processString(candidate.text)
        let probability = identifier.languageHypotheses(withMaximum: 2)[NLLanguage(rawValue: code)] ?? 0
        return probability >= 0.8 && (candidate.constrainedLanguageProbability ?? 0.5) < 0.35
    }

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

enum PairLanguageEvidencePolicy {
    static func preferredLanguage(in candidates: [RecognitionCandidate], pair: LanguagePair) -> AppLanguage? {
        guard pair.includesHindi else { return nil }
        if pair.isEnglishHindi { return preferredLanguage(in: candidates) }

        let partner = pair.traveler == .hindiIndia ? pair.local : pair.traveler
        guard let european = candidates.first(where: { $0.language == partner }),
              let hindi = candidates.first(where: { $0.language == .hindiIndia }),
              let languageCode = partner.locale.language.languageCode?.identifier else { return nil }

        // The Hindi dictation model does not report word confidence. A short
        // or weak competitor can outscore it even when Hindi captured the turn.
        let europeanLetters = european.text.filter(\.isLetter).count
        if europeanLetters >= 8, (european.confidence ?? 0) >= 0.8 {
            let identifier = NLLanguageRecognizer()
            identifier.processString(european.text)
            if (identifier.languageHypotheses(withMaximum: 3)[NLLanguage(rawValue: languageCode)] ?? 0) >= 0.5 {
                return partner
            }
        }

        // Dictation also produces Devanagari fragments from some non-Hindi
        // audio. Require a substantial Hindi reading before preferring it.
        let hindiLetters = hindiScriptLetterCount(hindi.text)
        guard hindiLetters >= 6,
              (european.confidence ?? 0) < 0.8 || europeanLetters < 5 else { return nil }
        return .hindiIndia
    }

    static func preferredLanguage(in candidates: [RecognitionCandidate]) -> AppLanguage? {
        guard let english = candidates.first(where: { $0.language == .englishUS }),
              let hindi = candidates.first(where: { $0.language == .hindiIndia }) else { return nil }
        guard hasStrongHindiScriptEvidence(hindi.text) else { return .englishUS }

        // Both recognizers can spell the other language phonetically. Restricting
        // text identification to English and Hindi makes Romanized Hindi score
        // almost 1.0 for English. Check English independently of that prior.
        return isConfidentEnglish(english) ? .englishUS : .hindiIndia
    }

    static func isConfidentEnglish(_ candidate: RecognitionCandidate) -> Bool {
        let transcript = Transcript(text: candidate.text, isFinal: candidate.isFinal, confidence: candidate.confidence,
                                    lowConfidenceFraction: candidate.lowConfidenceFraction)
        guard !transcript.isUncertain else { return false }
        let detector = NLLanguageRecognizer()
        detector.processString(candidate.text)
        return (detector.languageHypotheses(withMaximum: 1)[.english] ?? 0) >= 0.5
    }

    static func constrainedProbability(
        base: Double?,
        text: String,
        expected: AppLanguage,
        pair: LanguagePair
    ) -> Double? {
        guard pair.isEnglishHindi else { return base }

        guard hasStrongHindiScriptEvidence(text),
              text.range(of: #"\p{Latin}"#, options: .regularExpression) == nil else { return base }
        let value = ContinuousLanguageDecisionPolicy.clamp(base ?? 0.5)
        return expected == .hindiIndia ? max(value, 0.98) : min(value, 0.02)
    }

    static func hasStrongHindiScriptEvidence(_ text: String) -> Bool {
        hindiScriptLetterCount(text) >= 2
    }

    private static func hindiScriptLetterCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(into: 0) { count, scalar in
            if (0x0900...0x097F).contains(Int(scalar.value)) && CharacterSet.letters.contains(scalar) {
                count += 1
            }
        }
    }
}

struct ContinuousDraftSelector {
    private(set) var selectedLanguage: AppLanguage?
    private var pendingLanguage: AppLanguage?
    private var pendingCount = 0

    mutating func select(candidates: [RecognitionCandidate], pair: LanguagePair) -> RecognitionCandidate? {
        if let mixed = MixedLanguageTurn.reading(candidates, pair: pair) {
            let others = candidates.filter { $0.language != mixed.language }
            return select(candidates: others + [mixed], preferredLanguage: mixed.language)
        }
        let preferred = PairLanguageEvidencePolicy.preferredLanguage(in: candidates, pair: pair)
        return select(candidates: candidates, preferredLanguage: preferred)
    }

    mutating func select(
        candidates: [RecognitionCandidate],
        preferredLanguage: AppLanguage? = nil,
        requiredLead: Double = ContinuousLanguageDecisionPolicy.minimumWinnerMargin,
        consecutiveUpdates: Int = 2
    ) -> RecognitionCandidate? {
        let ranked = candidates.sorted {
            if let preferredLanguage, $0.language != $1.language { return $0.language == preferredLanguage }
            if abs($0.score - $1.score) > .ulpOfOne { return $0.score > $1.score }
            return $0.language.rawValue < $1.language.rawValue
        }
        guard let leader = ranked.first else {
            reset()
            return nil
        }
        guard let selectedLanguage,
              let selected = ranked.first(where: { $0.language == selectedLanguage }) else {
            self.selectedLanguage = leader.language
            clearPendingSwitch()
            return leader
        }
        guard leader.language != selectedLanguage else {
            clearPendingSwitch()
            return selected
        }
        guard leader.language == preferredLanguage || leader.score - selected.score >= max(requiredLead, 0) else {
            clearPendingSwitch()
            return selected
        }

        if pendingLanguage == leader.language {
            pendingCount += 1
        } else {
            pendingLanguage = leader.language
            pendingCount = 1
        }
        if pendingCount >= max(consecutiveUpdates, 1) {
            self.selectedLanguage = leader.language
            clearPendingSwitch()
            return leader
        }
        return selected
    }

    mutating func reset() {
        selectedLanguage = nil
        clearPendingSwitch()
    }

    private mutating func clearPendingSwitch() {
        pendingLanguage = nil
        pendingCount = 0
    }
}
