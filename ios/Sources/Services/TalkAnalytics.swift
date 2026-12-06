import Foundation

/// Stored only as part of a conversation the user chose to save. The revision
/// certifies that its successful turns were observed in the same consent period.
struct TalkMilestones: Codable, Equatable, Sendable {
    let consentRevision: Int
    var listened = false
    var firstTurn = false
    var twoWay = false
}

/// Manual and continuous views can own the same live conversation. Weak values
/// let them share the listening timer and pending history action across a handoff.
@MainActor
final class TalkAnalyticsSession {
    enum Origin {
        case new, history, continuation
    }

    private static let sessions = NSMapTable<NSUUID, TalkAnalyticsSession>.strongToWeakObjects()
    private weak var recorder: ProductAnalytics?
    private let revision: Int
    private var pair: LanguagePair?
    private var progress: TalkMilestones?
    private var awaitingHistoryResume = false
    private var listeningStarted: ContinuousClock.Instant?
    private var speakers: [UUID: SpeakerSide] = [:]
    private var unresolved: Set<UUID> = []

    private init(_ conversation: ConversationRecord, origin: Origin, recorder: ProductAnalytics) {
        self.recorder = recorder
        revision = recorder.consentRevision
        if origin == .new {
            pair = conversation.languagePair
            progress = TalkMilestones(consentRevision: revision)
        } else if let saved = conversation.talkMilestones, saved.consentRevision == revision {
            progress = saved
            for turn in conversation.turns where !turn.translatedText.isEmpty && !turn.warnings.contains(.unresolvedSpeaker) {
                speakers[turn.id] = turn.speaker
            }
        }
    }

    static func open(_ conversation: ConversationRecord, origin: Origin, recorder: ProductAnalytics?) -> TalkAnalyticsSession? {
        guard let recorder, recorder.isEnabled else { return nil }
        let id = conversation.id as NSUUID
        let session: TalkAnalyticsSession
        if let existing = sessions.object(forKey: id),
           existing.recorder === recorder, existing.revision == recorder.consentRevision {
            session = existing
        } else {
            session = TalkAnalyticsSession(conversation, origin: origin, recorder: recorder)
            sessions.setObject(session, forKey: id)
        }
        if origin == .history {
            session.awaitingHistoryResume = true
            session.pair = nil
            session.unresolved.removeAll()
        }
        return session
    }

    private var enabled: Bool {
        guard let recorder else { return false }
        return recorder.isEnabled && recorder.consentRevision == revision
    }

    var milestones: TalkMilestones? { enabled ? progress : nil }

    private func record(_ event: UsageEvent, layout: UsageLayout, outcome: UsageOutcome? = nil, elapsed: TimeInterval? = nil) {
        guard enabled else { return }
        recorder?.record(event, pair: pair, layout: layout, outcome: outcome, elapsed: elapsed)
    }

    private func resumeHistoryIfNeeded(layout: UsageLayout) {
        guard awaitingHistoryResume else { return }
        awaitingHistoryResume = false
        record(.talkHistoryResumed, layout: layout)
    }

    func listening(layout: UsageLayout, at instant: ContinuousClock.Instant = .now) {
        guard enabled else { return }
        resumeHistoryIfNeeded(layout: layout)
        guard progress != nil else { return }
        if progress?.firstTurn == false, listeningStarted == nil { listeningStarted = instant }
        guard progress?.listened == false else { return }
        progress?.listened = true
        record(.talkListeningStarted, layout: layout)
    }

    func unresolvedTurn(_ id: UUID) {
        if enabled && progress != nil { unresolved.insert(id) }
    }

    func committed(_ id: UUID, speaker: SpeakerSide, layout: UsageLayout,
                   endpoint: ContinuousClock.Instant?, translatedAt: ContinuousClock.Instant = .now) {
        guard enabled, speakers[id] == nil else { return }
        // A committed typed turn can resume history without ever opening the mic.
        resumeHistoryIfNeeded(layout: layout)
        speakers[id] = speaker
        if let endpoint {
            record(.talkTurnLatency, layout: layout, elapsed: seconds(from: endpoint, to: translatedAt))
        }
        guard progress != nil else { return }
        if progress?.firstTurn == false {
            progress?.firstTurn = true
            record(.talkFirstSuccessfulTurn, layout: layout, elapsed: listeningStarted.map { seconds(from: $0, to: translatedAt) })
            listeningStarted = nil
        }
        if progress?.twoWay == false, speakers.values.contains(speaker.other) {
            progress?.twoWay = true
            record(.talkTwoWayConversation, layout: layout)
        }
    }

    func corrected(_ id: UUID, speaker: SpeakerSide, layout: UsageLayout) {
        guard enabled else { return }
        if unresolved.remove(id) != nil {
            // First translation of a live unresolved turn. Its original endpoint
            // would include time waiting for a human to identify the speaker.
            committed(id, speaker: speaker, layout: layout, endpoint: nil)
        } else if speakers[id] != nil {
            // Reattribute the existing turn so a later reply sees its corrected side.
            speakers[id] = speaker
        }
    }

    private func seconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> TimeInterval {
        let duration = start.duration(to: end).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }

    func paused(_ reason: UsageOutcome, layout: UsageLayout) { record(.talkPaused, layout: layout, outcome: reason) }
    static func failureOutcome(for error: Error, fallback: UsageOutcome) -> UsageOutcome {
        switch error as? PipelineError {
        case .permissionDenied: .talkPermissionDenied
        case .assetsUnavailable: .talkAssetsUnavailable
        case .noSpeech: .talkNoSpeech
        default: fallback
        }
    }

    func failed(_ error: Error, layout: UsageLayout, fallback: UsageOutcome = .talkOtherError) {
        record(.talkError, layout: layout, outcome: Self.failureOutcome(for: error, fallback: fallback))
    }
    func replayed(layout: UsageLayout) { record(.talkReplay, layout: layout) }
}
