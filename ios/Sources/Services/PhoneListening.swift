import Accelerate
import AVFoundation

@MainActor
protocol PhoneListening: AnyObject {
    func requestPermission() async -> Bool
    func listen(for round: UUID, pair: LanguagePair, strategy: OnDeviceTranslationStrategy,
                report: @escaping (PhoneListeningEvent) -> Void)
    func grant()
    func stop()
}

enum PhoneListeningEvent {
    case listening
    case speech(UInt8)
    case draft(String)
    case translating
    case result(PhoneTurn)
    case interrupted(String)
}

/// A short listening round uses the same speech boundaries, multilingual recognition and
/// translation strategy as single-phone conversations. Only the winning mic translates.
@MainActor
final class PhoneMicrophone: PhoneListening {
    private let capture = MicrophoneCaptureSession()
    private let detector = SileroVoiceActivityDetector()
    private var recognition = AppleContinuousSpeechRecognizer()
    private var translator = AppleTranslationEngine()
    private var task: Task<Void, Never>?
    private var round: UUID?
    private var granted = false
    private var boundary: CMTimeRange?
    private var pair = LanguagePair()
    private var report: ((PhoneListeningEvent) -> Void)?
    private var levels: [Float] = []

    func requestPermission() async -> Bool { await capture.requestPermission() }

    func listen(for round: UUID, pair: LanguagePair, strategy: OnDeviceTranslationStrategy,
                report: @escaping (PhoneListeningEvent) -> Void) {
        stop()
        self.round = round
        self.pair = pair
        self.report = report
        recognition = AppleContinuousSpeechRecognizer()
        translator = AppleTranslationEngine(strategy: strategy)
        capture.onCaptureFailed = { report(.interrupted($0)) }
        capture.onCaptureLimitReached = { report(.interrupted("Listening paused. Tap Play to resume.")) }
        capture.onCaptureInterrupted = { _ in report(.interrupted("Audio interrupted. Tap Play to resume.")) }
        task = Task { [weak self, recognition] in
            guard let self else { return }
            do {
                try await detector.prepare()
                try Task.checkCancellation()
                try await recognition.start(pair: pair, onDraft: { draft in
                    if let draft, draft.language == pair.traveler { report(.draft(draft.text)) }
                }, onFailure: { report(.interrupted($0.localizedDescription)) })
                try Task.checkCancellation()
                try capture.start(generation: round) { [weak self] captured in
                    guard let self, self.round == round else { return .finish(.finished) }
                    return try await self.consume(captured)
                }
                report(.listening)
            } catch {
                if self.round == round { report(.interrupted(error.localizedDescription)) }
            }
        }
    }

    private func consume(_ captured: CapturedAudioBuffer) async throws -> CaptureBufferDisposition {
        let buffer = captured.buffer
        try recognition.append(buffer, at: captured.audioTime)
        if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var rms: Float = 0
            vDSP_rmsqv(samples, vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            levels.append(rms)
            if levels.count > 12 { levels.removeFirst() }
        }
        let result = try await detector.process(VoiceActivityInput(buffer: buffer, audioTime: captured.audioTime))
        guard captured.generation == round else { return .finish(.finished) }
        for event in result.events {
            switch event {
            case .speechStarted(let start):
                recognition.beginUtterance(at: start)
                let peak = max(0.00001, levels.max() ?? 0)
                let decibels = min(100, max(0, 100 + 20 * log10(peak)))
                report?(.speech(UInt8(decibels)))
            case .speechEnded(let range, _):
                _ = recognition.takeDraft(in: range) { _ in }
                _ = try recognition.finishInput()
                boundary = range
                finishIfGranted()
                return .finish(.finished)
            }
        }
        return .continueCapture
    }

    func grant() {
        granted = true
        finishIfGranted()
    }

    private func finishIfGranted() {
        guard granted, let range = boundary, let round, let report else { return }
        boundary = nil
        report(.translating)
        task = Task { [weak self, recognition, translator, pair] in
            guard let self else { return }
            do {
                try await capture.stop()
                let decision = try await recognition.finalizeUtterance(in: range)
                try Task.checkCancellation()
                let local = decision.selected.language == pair.traveler ? decision.selected : decision.alternate
                guard let local, local.language == pair.traveler else { throw PipelineError.noSpeech }
                let source = try TurnTextPolicy.validatedFinal(local.text, field: "speech")
                let output = try await translator.translate(source, source: pair.traveler.language, target: pair.local.language)
                try Task.checkCancellation()
                report(.result(PhoneTurn(id: round, original: source, translation: output)))
            } catch {
                if self.round == round { report(.interrupted(error.localizedDescription)) }
            }
        }
    }

    func stop() {
        round = nil
        task?.cancel()
        task = nil
        capture.cancel()
        recognition.stop()
        translator.cancel()
        levels = []
        granted = false
        boundary = nil
        report = nil
    }
}
