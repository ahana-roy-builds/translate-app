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
    private let basic: BasicConversationCounts?
    private let revision: Int
    private var pair: LanguagePair?
    private var progress: TalkMilestones?
    private var awaitingHistoryResume = false
    private var listeningStarted: ContinuousClock.Instant?
    private var speakers: [UUID: SpeakerSide] = [:]
    private var unresolved: Set<UUID> = []

    private init(_ conversation: ConversationRecord, origin: Origin, recorder: ProductAnalytics) {
        self.recorder = recorder
        basic = BasicConversationCounts.open(conversation.id, origin: origin, counts: recorder.basic)
        revision = recorder.consentRevision
        guard recorder.isEnabled else { return }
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
        guard let recorder, recorder.isEnabled || recorder.basic?.active == true else { return nil }
        let id = conversation.id as NSUUID
        let session: TalkAnalyticsSession
        if let existing = sessions.object(forKey: id),
           existing.recorder === recorder, existing.revision == recorder.consentRevision,
           existing.basic?.revision == (recorder.basic?.active == true ? recorder.basic?.revision : nil) {
            session = existing
        } else {
            session = TalkAnalyticsSession(conversation, origin: origin, recorder: recorder)
            sessions.setObject(session, forKey: id)
        }
        if origin == .history {
            session.basic?.openedHistory()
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
        basic?.started()
        guard enabled else { return }
        resumeHistoryIfNeeded(layout: layout)
        guard progress != nil else { return }
        if progress?.firstTurn == false, listeningStarted == nil { listeningStarted = instant }
        guard progress?.listened == false else { return }
        progress?.listened = true
        record(.talkListeningStarted, layout: layout)
    }

    func unresolvedTurn(_ id: UUID) {
        basic?.unresolved.insert(id)
        if enabled && progress != nil { unresolved.insert(id) }
    }

    func committed(_ id: UUID, speaker: SpeakerSide, layout: UsageLayout,
                   endpoint: ContinuousClock.Instant?, translatedAt: ContinuousClock.Instant = .now) {
        basic?.committed(id, speaker: speaker)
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
        basic?.corrected(id, speaker: speaker)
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

// Only live conversations need these local IDs to deduplicate corrections and layout hand-offs.
// Nothing identifying a conversation or speaker goes into a CountPacket.
@MainActor
private final class BasicConversationCounts {
    private static let sessions = NSMapTable<NSUUID, BasicConversationCounts>.strongToWeakObjects()
    private weak var counts: BasicUsageCounts?
    let revision: Int
    private let fresh: Bool
    private var didStart = false
    private var didTranslateBoth = false
    private var awaitingResume = false
    private var speakers: [UUID: SpeakerSide] = [:]
    var unresolved: Set<UUID> = []

    init(counts: BasicUsageCounts, fresh: Bool) {
        self.counts = counts
        revision = counts.revision
        self.fresh = fresh
    }

    static func open(_ id: UUID, origin: TalkAnalyticsSession.Origin, counts: BasicUsageCounts?) -> BasicConversationCounts? {
        guard let counts, counts.active else { return nil }
        if let existing = sessions.object(forKey: id as NSUUID), existing.counts === counts, existing.revision == counts.revision { return existing }
        let result = BasicConversationCounts(counts: counts, fresh: origin == .new)
        sessions.setObject(result, forKey: id as NSUUID)
        return result
    }

    func openedHistory() { awaitingResume = true }

    func started() {
        guard let counts, counts.active, counts.revision == revision else { return }
        if awaitingResume {
            counts.countConversation(.historyResumed)
            awaitingResume = false
        }
        if fresh && !didStart {
            counts.countConversation(.started)
            didStart = true
        }
    }

    func committed(_ id: UUID, speaker: SpeakerSide) {
        guard let counts, counts.active, counts.revision == revision else { return }
        started()
        guard fresh, speakers[id] == nil else { return }
        if speakers.isEmpty {
            counts.countConversation(.firstTranslation)
            counts.milestone(.firstTranslation)
        }
        speakers[id] = speaker
        if !didTranslateBoth && speakers.values.contains(speaker.other) {
            counts.countConversation(.twoWay)
            didTranslateBoth = true
        }
    }

    func corrected(_ id: UUID, speaker: SpeakerSide) {
        if unresolved.remove(id) != nil { committed(id, speaker: speaker) }
        else if speakers[id] != nil { speakers[id] = speaker }
    }
}
