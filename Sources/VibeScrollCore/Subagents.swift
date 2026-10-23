import Foundation

/// What a hook event says about a session's subagents.
///
/// Agents now hand work to subagents, often in the background: the main thread
/// ends its turn — a `Stop`, exactly like finishing — while the subagents carry
/// on, and wakes again when they report back. Read naively that is a session
/// that finished, then started again by itself, then finished a second time:
/// two "done" sounds for one piece of work, the first of them false.
///
/// Every agent that has subagents marks the events that come from one. Claude
/// Code and Codex send `agent_id` on any hook fired inside a subagent, and
/// bracket each with `SubagentStart`/`SubagentStop`; Cursor does the same with
/// `subagentStart`/`subagentStop` and a `subagent_id`. Those events are about
/// the subagent, not the session's own turn, and are kept apart here.
public enum SubagentSignal: Equatable, Sendable {
    /// A subagent began.
    case started(String)
    /// A subagent did something — a tool call, a permission request.
    case heard(String)
    /// A subagent finished.
    case stopped(String)
}

public enum Subagents {
    /// Stands in for the id when an agent brackets a subagent without naming
    /// it. The store counts these rather than collapsing them into one.
    public static let unnamed = "_unnamed"

    /// How long after the last subagent finishes the main thread is given to
    /// pick up again before the session counts as done. Claude Code wakes
    /// within a few seconds of a background agent reporting back; waiting a
    /// little longer than that is what keeps the single "done" from being a
    /// premature one.
    public static let finishGrace: TimeInterval = 15

    /// A subagent not heard from in this long is assumed gone — its stop was
    /// missed, or the agent quit. Long, because a subagent inside a slow build
    /// is legitimately silent; held forever, though, a missed stop would keep
    /// a finished session "working" until the app restarted.
    public static let staleAfter: TimeInterval = 900

    private static let startNames: Set<String> = ["SubagentStart", "subagentStart"]
    private static let stopNames: Set<String> = ["SubagentStop", "subagentStop"]

    /// `nil` for an event from the session's own thread.
    public static func signal(for event: AgentEvent) -> SubagentSignal? {
        if startNames.contains(event.eventName) { return .started(event.subagentId ?? unnamed) }
        if stopNames.contains(event.eventName) { return .stopped(event.subagentId ?? unnamed) }
        // A subagent killed by an API error ends with StopFailure, not
        // SubagentStop. Missed, it would be counted as running until it went
        // stale — fifteen minutes of a session "waiting on 52 subagents" that
        // all died at the rate limit.
        if event.eventName == "StopFailure", let id = event.subagentId, !id.isEmpty {
            return .stopped(id)
        }
        if let id = event.subagentId, !id.isEmpty { return .heard(id) }
        return nil
    }
}

/// What an API error ending a turn means for the session.
public enum TurnFailure {
    /// The account's limit: nothing on it can work until the limit resets, so
    /// the session's subagents are finished too, and it is done now — no
    /// waiting on any of them.
    public static func isRateLimit(_ failure: String?) -> Bool {
        failure == "rate_limit"
    }

    /// Any other API error ended the turn: the work did not finish, and the
    /// user is the one who can retry it.
    public static func needsYou(_ failure: String?) -> Bool {
        guard let failure else { return false }
        return !isRateLimit(failure)
    }
}
