import Foundation

/// In-memory store of agent sessions.
///
/// Pure logic, deliberately not thread-safe and free of wall-clock reads:
/// callers pass `now` so behaviour is deterministic and testable. The daemon
/// confines all access to the main actor.
public final class SessionStore {
    /// `done` sessions fall back to `idle` after this much quiet time.
    public var doneToIdleAfter: TimeInterval
    /// `idle` sessions are removed after this much quiet time.
    public var removeIdleAfter: TimeInterval
    /// Working/waiting sessions with no update for this long are removed: the
    /// agent almost certainly died without a `Stop` event.
    public var staleActiveAfter: TimeInterval
    /// The same, for a session that went quiet *inside a tool call*. A build or
    /// a test suite reports nothing while it runs, so the short window made a
    /// ten-minute one vanish from the list mid-run and reappear as `done` when
    /// it finished. Silence there is expected, not evidence of death.
    public var staleToolCallAfter: TimeInterval
    /// A merely `registered` session (agent open but never started working) is
    /// dropped sooner: it reappears as `working` the moment the agent does
    /// anything, so a quiet/abandoned one shouldn't linger as "running".
    public var staleRegisteredAfter: TimeInterval

    private var byID: [String: AgentSession] = [:]

    public init(doneToIdleAfter: TimeInterval = 30,
                removeIdleAfter: TimeInterval = 600,
                staleActiveAfter: TimeInterval = 300,
                staleToolCallAfter: TimeInterval = 1800,
                staleRegisteredAfter: TimeInterval = 90) {
        self.doneToIdleAfter = doneToIdleAfter
        self.removeIdleAfter = removeIdleAfter
        self.staleActiveAfter = staleActiveAfter
        self.staleToolCallAfter = staleToolCallAfter
        self.staleRegisteredAfter = staleRegisteredAfter
    }

    public func clear() {
        byID.removeAll()
        past = []
    }

    public func remove(id: String) {
        byID.removeValue(forKey: id)
        past.removeAll { $0.id == id }
    }

    // MARK: - Past sessions

    /// Sessions that have closed or gone quiet for good, newest first. Kept
    /// apart from the live ones, so nothing that counts or reacts to live
    /// sessions sees them; one that speaks up again leaves this list.
    public private(set) var past: [AgentSession] = []
    /// More than are shown, so that ones hidden as archived do not use up the
    /// places of those that are not.
    public static let maxPast = 40
    public static let maxPastShown = 8
    public static let keepPastFor: TimeInterval = 24 * 3600

    /// Puts back the list saved by an earlier run.
    public func restorePast(_ sessions: [AgentSession], now: Date) {
        past = sessions.filter { byID[$0.id] == nil }
        trimPast(now: now)
    }

    /// Takes a session off the live list and remembers it.
    private func retire(_ id: String, ended: Bool) {
        guard var session = byID.removeValue(forKey: id) else { return }
        // Opened and closed without a word said: nothing to go back to.
        guard session.state != .registered || session.title != nil else { return }
        session.state = .idle
        session.stateSince = session.updatedAt
        session.isInToolCall = false
        session.subagents = [:]
        session.mainStoppedAt = nil
        session.subagentsFinishedAt = nil
        session.hasEnded = ended
        if ended {
            // Its tab is free for something else now.
            session.terminalTTY = nil
            session.terminalFocusURL = nil
        }
        past.removeAll { $0.id == id }
        past.append(session)
        trimPast(now: session.updatedAt)
    }

    private func trimPast(now: Date) {
        past = Array(past.filter { now.timeIntervalSince($0.updatedAt) < Self.keepPastFor }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(Self.maxPast))
    }

    /// Updates the display title for a session. Called asynchronously after
    /// transcript title resolution completes off the main thread.
    public func updateTitle(id: String, title: String) {
        if let index = past.firstIndex(where: { $0.id == id }) { past[index].title = title }
        guard byID[id] != nil else { return }
        byID[id]?.title = title
    }

    /// Updates the display model for a session, picking up a `/model` switch
    /// mid-session that hook payloads don't report.
    public func updateModel(id: String, model: String) {
        guard byID[id] != nil else { return }
        byID[id]?.model = model
    }

    /// Adds a usage delta to a session's running total.
    ///
    /// Deltas, not totals: `TranscriptReader` reads incrementally from a stored
    /// byte offset, so each scan returns only what is new. Adding is therefore
    /// the correct operation, and a scan that races with `prune` deleting the
    /// session is simply dropped rather than resurrecting it.
    public func addUsage(id: String, tokens: Int, costUSD: Double) {
        guard var session = byID[id] else { return }
        session.tokens = (session.tokens ?? 0) + max(0, tokens)
        session.costUSD = (session.costUSD ?? 0) + max(0, costUSD)
        byID[id] = session
    }

    /// Corrects a session's state after the fact — used when an async check
    /// (e.g. reading the transcript to see how the agent ended its turn)
    /// determines the state we set synchronously was wrong.
    ///
    /// Only applies when the session is *still* in `expected` state from the
    /// *same* transition (`since` matches `stateSince`): if a newer event has
    /// already moved the session on, this is a no-op — the correction targets
    /// a transition that no longer exists, and must never clobber fresher
    /// state. `stateSince` is preserved (this corrects the existing
    /// transition; it isn't a new one).
    public func refineState(id: String, from expected: AgentState, to refined: AgentState, since: Date) {
        guard var session = byID[id], session.state == expected, session.stateSince == since else { return }
        session.state = refined
        byID[id] = session
    }

    /// Applies an event, creating or updating the matching session.
    /// Returns the updated session, or `nil` if the event maps to no state.
    @discardableResult
    public func apply(_ event: AgentEvent, now: Date) -> AgentSession? {
        // A session-end event (agent quit/closed) removes the session at once,
        // so it doesn't linger as "done" until the idle timeout.
        if StateMapper.isSessionEnd(for: event.agentKind, eventName: event.eventName) {
            byID[event.sessionId]?.updatedAt = now
            retire(event.sessionId, ended: true)
            return nil
        }
        // A subagent's own events are about the subagent, not the session's
        // turn: they are counted, and never end the session.
        if let signal = Subagents.signal(for: event) {
            return applySubagent(signal, event: event, now: now)
        }
        guard var state = StateMapper.state(for: event.agentKind, eventName: event.eventName) else {
            return nil
        }
        // An API error other than the limit ended the turn: the work did not
        // finish, and retrying it is up to the user.
        if TurnFailure.needsYou(event.failure) { state = .waiting }
        let failureNote = event.failure.map {
            String(localized: "Stopped on an API error (\($0))")
        }

        // Recovered from the transcript's location when the agent reports one
        // (Claude Code does); that beats any `cwd` seen, which may already be
        // a subfolder if the app started mid-session.
        let root = event.project.flatMap { cwd in
            event.transcriptPath.flatMap { ProjectPath.sessionRoot(cwd: cwd, transcriptPath: $0) }
        }

        // A tool event with no usable signal keeps the previous topic rather
        // than resetting to `.generic` — see CategoryResolver.category.
        let resolvedTopic = CategoryResolver.category(
            toolName: event.toolName, target: event.toolTarget
        )

        // Recomputed on every event rather than only being set: any event that
        // is not a tool-call start clears it, which is exactly when the agent
        // has started reporting again.
        let inToolCall = StateMapper.isToolCallStart(
            for: event.agentKind, eventName: event.eventName
        )

        if var existing = byID[event.sessionId] {
            if TurnFailure.isRateLimit(event.failure) {
                // The account is out: its subagents are dead too, whether or
                // not each said so. Done now, not after waiting on them.
                existing.subagents.removeAll()
                existing.mainStoppedAt = nil
                existing.subagentsFinishedAt = nil
            } else if state == .done, !existing.subagents.isEmpty {
                // Its own turn ended with subagents still out: not done. The
                // "done" waits until they are back and it has not picked up.
                state = .working
                existing.mainStoppedAt = existing.mainStoppedAt ?? now
            } else {
                // Its own thread is talking again, or truly finished.
                existing.mainStoppedAt = nil
                existing.subagentsFinishedAt = nil
            }
            if existing.state != state { existing.stateSince = now }
            existing.state = state
            existing.updatedAt = now
            if let project = event.project { existing.project = project }
            // Sticky: the first folder seen, unless the transcript says better.
            if let root { existing.workspace = root }
            else if existing.workspace == nil { existing.workspace = event.project }
            if let model = event.model { existing.model = model }
            if let program = event.terminalProgram { existing.terminalProgram = program }
            if let tty = event.terminalTTY { existing.terminalTTY = tty }
            if let focusURL = event.terminalFocusURL { existing.terminalFocusURL = focusURL }
            if let host = event.hostBundleID { existing.hostBundleID = host }
            if let path = event.transcriptPath { existing.transcriptPath = path }
            if let toolName = event.toolName { existing.toolName = toolName }
            existing.isInToolCall = inToolCall
            if let resolvedTopic, resolvedTopic != existing.topic {
                existing.topic = resolvedTopic
                existing.topicSince = now
            }
            existing.message = failureNote ?? event.message
            byID[event.sessionId] = existing
            return existing
        }

        var session = AgentSession(
            id: event.sessionId,
            agentKind: event.agentKind,
            project: event.project,
            workspace: root ?? event.project,
            state: state,
            message: failureNote ?? event.message,
            model: event.model,
            toolName: event.toolName,
            isInToolCall: inToolCall,
            topic: resolvedTopic,
            source: .hook,
            updatedAt: now,
            terminalProgram: event.terminalProgram,
            terminalTTY: event.terminalTTY,
            terminalFocusURL: event.terminalFocusURL,
            hostBundleID: event.hostBundleID
        )
        session.transcriptPath = event.transcriptPath
        // Back from the past list, under the name it had there.
        session.title = past.first { $0.id == event.sessionId }?.title
        past.removeAll { $0.id == event.sessionId }
        byID[event.sessionId] = session
        return session
    }

    /// Demotes stale `done` sessions to `idle`, removes long-idle ones, and
    /// drops active sessions that have gone quiet (agent died without `Stop`).
    /// Applies a subagent's event to the session it belongs to.
    ///
    /// The session's state moves only where the subagent's news is the
    /// user's: one asking permission is waiting on you, and one carrying on
    /// after that is working again. A finish is never "done" — that belongs
    /// to the session's own turn.
    private func applySubagent(_ signal: SubagentSignal, event: AgentEvent, now: Date) -> AgentSession? {
        var session: AgentSession
        if let existing = byID[event.sessionId] {
            session = existing
        } else {
            // A stop for a session never seen has nothing to stop.
            if case .stopped = signal { return nil }
            session = AgentSession(id: event.sessionId, agentKind: event.agentKind,
                                   project: event.project, workspace: event.project,
                                   state: .working, source: .hook, updatedAt: now)
            session.title = past.first { $0.id == event.sessionId }?.title
            past.removeAll { $0.id == event.sessionId }
        }
        session.updatedAt = now
        if let project = event.project, session.project == nil { session.project = project }

        switch signal {
        case .started(let id), .heard(let id):
            session.subagents[key(for: id, starting: signal == .started(id), in: session)] = now
            session.subagentsFinishedAt = nil
            let mapped = StateMapper.state(for: event.agentKind, eventName: event.eventName)
            if mapped == .waiting {
                setState(.waiting, on: &session, now: now)
            } else if session.state != .working {
                // Back from a permission prompt, or heard after the session
                // had already been called done — a start that went unseen.
                if session.state == .done || session.state == .idle {
                    session.mainStoppedAt = session.mainStoppedAt ?? now
                }
                setState(.working, on: &session, now: now)
            }
            if case .heard = signal {
                if let toolName = event.toolName { session.toolName = toolName }
                session.isInToolCall = StateMapper.isToolCallStart(
                    for: event.agentKind, eventName: event.eventName)
                if let message = event.message { session.message = message }
            }
        case .stopped(let id):
            removeSubagent(id, from: &session)
            if session.subagents.isEmpty, session.mainStoppedAt != nil {
                session.subagentsFinishedAt = now
            }
            // It may have been the one asking: it is gone now, so the session
            // is not waiting on anybody.
            if session.state == .waiting { setState(.working, on: &session, now: now) }
        }
        byID[event.sessionId] = session
        return session
    }

    /// Unnamed subagents are counted, not merged: each start gets a key of
    /// its own, and a heard event from one reuses the oldest.
    private func key(for id: String, starting: Bool, in session: AgentSession) -> String {
        guard id == Subagents.unnamed else { return id }
        let unnamed = session.subagents.keys.filter { $0.hasPrefix(Subagents.unnamed) }
        if !starting, let first = unnamed.sorted().first { return first }
        var n = unnamed.count
        while session.subagents["\(Subagents.unnamed)#\(n)"] != nil { n += 1 }
        return "\(Subagents.unnamed)#\(n)"
    }

    private func removeSubagent(_ id: String, from session: inout AgentSession) {
        if id == Subagents.unnamed {
            if let first = session.subagents.keys.filter({ $0.hasPrefix(Subagents.unnamed) }).sorted().first {
                session.subagents.removeValue(forKey: first)
            }
        } else {
            session.subagents.removeValue(forKey: id)
        }
    }

    private func setState(_ state: AgentState, on session: inout AgentSession, now: Date) {
        guard session.state != state else { return }
        session.state = state
        session.stateSince = now
    }

    /// Advances the clock-driven transitions. Returns the sessions that just
    /// became done here rather than on an event — the ones whose subagents
    /// finished and whose own thread did not pick up again — so the caller
    /// can announce them exactly as it would a `Stop`.
    @discardableResult
    public func prune(now: Date) -> [AgentSession] {
        var finished: [AgentSession] = []
        for id in Array(byID.keys) {
            guard var session = byID[id] else { continue }

            // A subagent whose stop was missed would otherwise keep the
            // session working for ever.
            if !session.subagents.isEmpty {
                session.subagents = session.subagents.filter {
                    now.timeIntervalSince($0.value) < Subagents.staleAfter
                }
                if session.subagents.isEmpty, session.mainStoppedAt != nil,
                   session.subagentsFinishedAt == nil {
                    session.subagentsFinishedAt = now
                }
                byID[id] = session
            }
            if session.mainStoppedAt != nil, session.subagents.isEmpty,
               let back = session.subagentsFinishedAt,
               now.timeIntervalSince(back) >= Subagents.finishGrace {
                session.mainStoppedAt = nil
                session.subagentsFinishedAt = nil
                session.state = .done
                session.stateSince = now
                session.updatedAt = now
                byID[id] = session
                finished.append(session)
                continue
            }

            let quiet = now.timeIntervalSince(session.updatedAt)
            switch session.state {
            case .done:
                if quiet >= doneToIdleAfter {
                    var s = session
                    s.state = .idle
                    s.updatedAt = now
                    s.stateSince = now
                    byID[id] = s
                }
            case .idle:
                if quiet >= removeIdleAfter { retire(id, ended: false) }
            case .registered:
                if quiet >= staleRegisteredAfter { retire(id, ended: false) }
            case .working, .waiting:
                // Inside a tool call the agent is *meant* to be silent for as
                // long as the tool takes; only the short window carries the
                // meaning "died without a Stop".
                // Subagents count as a tool call: the session's own thread
                // is quiet on purpose while they work.
                let patient = session.isInToolCall || !session.subagents.isEmpty
                    || session.mainStoppedAt != nil
                let limit = patient ? staleToolCallAfter : staleActiveAfter
                if quiet >= limit { retire(id, ended: false) }
            }
        }
        trimPast(now: now)
        return finished
    }

    public var sessions: [AgentSession] { Array(byID.values) }

    /// Sessions ordered by attention priority then recency, for display.
    public var sorted: [AgentSession] {
        byID.values.sorted { lhs, rhs in
            let lp = lhs.state.attentionPriority
            let rp = rhs.state.attentionPriority
            if lp != rp { return lp > rp }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func session(id: String) -> AgentSession? { byID[id] }

    /// Live or past.
    public func anySession(id: String) -> AgentSession? {
        byID[id] ?? past.first { $0.id == id }
    }
}

extension AgentState {
    /// Higher means more deserving of the user's attention.
    var attentionPriority: Int {
        switch self {
        case .working: return 4
        case .waiting: return 3
        case .done: return 2
        case .registered: return 1
        case .idle: return 0
        }
    }
}
