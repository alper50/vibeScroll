import XCTest
@testable import VibeScrollCore

/// The flow these guard: a session hands work to background subagents and ends
/// its own turn; the subagents carry on; it wakes when they report back. One
/// piece of work, one "done" — not a done, a self-restart, and a second done.
final class SubagentTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 50_000)

    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    private func event(_ name: String, agent: String? = nil, kind: AgentKind = .claude,
                       session: String = "s1", tool: String? = nil, failure: String? = nil) -> AgentEvent {
        AgentEvent(sessionId: session, agentKind: kind, eventName: name, project: "/w/app",
                   subagentId: agent, toolName: tool, failure: failure, timestamp: t0)
    }

    // MARK: - Telling them apart

    func testSubagentEventsAreRecognised() {
        XCTAssertEqual(Subagents.signal(for: event("SubagentStart", agent: "a1")), .started("a1"))
        XCTAssertEqual(Subagents.signal(for: event("SubagentStop", agent: "a1")), .stopped("a1"))
        XCTAssertEqual(Subagents.signal(for: event("PreToolUse", agent: "a1")), .heard("a1"),
                       "a tool call from inside a subagent is the subagent's")
        XCTAssertNil(Subagents.signal(for: event("PreToolUse")), "the session's own")
        XCTAssertNil(Subagents.signal(for: event("Stop")))
        XCTAssertEqual(Subagents.signal(for: event("subagentStop", agent: "c1", kind: .cursor)), .stopped("c1"))
    }

    // MARK: - The flow

    func testTheOwnTurnEndingWithSubagentsOutIsNotDone() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        let s = store.apply(event("Stop"), now: at(2))!
        XCTAssertEqual(s.state, .working, "its work is not done")
        XCTAssertTrue(s.isWaitingOnSubagents)
        XCTAssertEqual(s.activeSubagents, 1)
    }

    func testASubagentWorkingDoesNotRestartTheSession() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        let stopped = store.apply(event("Stop"), now: at(2))!
        let heard = store.apply(event("PreToolUse", agent: "a1", tool: "Bash"), now: at(30))!
        XCTAssertEqual(heard.state, .working)
        XCTAssertEqual(heard.stateSince, stopped.stateSince, "no flicker: the state never changed")
        XCTAssertTrue(heard.isWaitingOnSubagents)
    }

    func testDoneComesOnceTheSubagentsAreBackAndTheSessionStaysQuiet() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("Stop"), now: at(2))
        store.apply(event("SubagentStop", agent: "a1"), now: at(60))

        XCTAssertTrue(store.prune(now: at(60 + Subagents.finishGrace - 1)).isEmpty, "still in the grace")
        XCTAssertEqual(store.session(id: "s1")?.state, .working)

        let finished = store.prune(now: at(60 + Subagents.finishGrace))
        XCTAssertEqual(finished.map(\.id), ["s1"], "announced once, from the clock")
        XCTAssertEqual(store.session(id: "s1")?.state, .done)
        XCTAssertTrue(store.prune(now: at(200)).isEmpty, "and only once")
    }

    func testTheSessionPickingUpAfterItsSubagentsIsOneContinuousTurn() {
        // Claude Code wakes when a background agent reports back.
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("Stop"), now: at(2))
        store.apply(event("SubagentStop", agent: "a1"), now: at(60))
        let resumed = store.apply(event("PreToolUse", tool: "Edit"), now: at(63))!
        XCTAssertEqual(resumed.state, .working)
        XCTAssertNil(resumed.mainStoppedAt)
        XCTAssertTrue(store.prune(now: at(100)).isEmpty, "no clock-driven done: it is talking again")

        let done = store.apply(event("Stop"), now: at(120))!
        XCTAssertEqual(done.state, .done, "now it is finished, and says so itself")
    }

    func testAForegroundSubagentChangesNothing() {
        // The session waits inside its turn; its Stop comes after the subagent.
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("SubagentStop", agent: "a1"), now: at(30))
        XCTAssertEqual(store.apply(event("Stop"), now: at(31))?.state, .done)
    }

    func testASubagentAskingPermissionIsWaitingOnYou() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        XCTAssertEqual(store.apply(event("Notification", agent: "a1"), now: at(5))?.state, .waiting)
        XCTAssertEqual(store.apply(event("PreToolUse", agent: "a1", tool: "Bash"), now: at(20))?.state, .working,
                       "approved: back to work")
    }

    func testSeveralSubagentsAreAllWaitedFor() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("SubagentStart", agent: "a2"), now: at(1))
        store.apply(event("Stop"), now: at(2))
        store.apply(event("SubagentStop", agent: "a1"), now: at(40))
        XCTAssertEqual(store.session(id: "s1")?.activeSubagents, 1)
        XCTAssertTrue(store.prune(now: at(200)).isEmpty, "one is still out")
        store.apply(event("SubagentStop", agent: "a2"), now: at(210))
        XCTAssertEqual(store.prune(now: at(210 + Subagents.finishGrace)).count, 1)
    }

    func testASubagentHeardWithoutItsStartIsStillCounted() {
        // Hooks installed before SubagentStart was: the first tool call is
        // the first sign of it.
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("PreToolUse", agent: "a1", tool: "Read"), now: at(1))
        XCTAssertEqual(store.apply(event("Stop"), now: at(2))?.state, .working)
    }

    func testAMissedStopDoesNotKeepTheSessionWorkingForever() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("Stop"), now: at(2))
        // Never heard from again.
        let later = at(1 + Subagents.staleAfter)
        store.prune(now: later)
        XCTAssertEqual(store.session(id: "s1")?.activeSubagents, 0)
        XCTAssertEqual(store.prune(now: later.addingTimeInterval(Subagents.finishGrace)).count, 1)
    }

    func testASessionWaitingOnSubagentsIsNotPrunedAsDead() {
        let store = SessionStore(staleActiveAfter: 300)
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("Stop"), now: at(2))
        store.prune(now: at(400))
        XCTAssertNotNil(store.session(id: "s1"), "its own thread is quiet on purpose")
    }

    func testUnnamedSubagentsAreCountedNotMerged() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit", kind: .codex), now: at(0))
        store.apply(event("SubagentStart", kind: .codex), now: at(1))
        store.apply(event("SubagentStart", kind: .codex), now: at(1))
        XCTAssertEqual(store.session(id: "s1")?.activeSubagents, 2)
        store.apply(event("SubagentStop", kind: .codex), now: at(5))
        XCTAssertEqual(store.session(id: "s1")?.activeSubagents, 1)
    }

    // MARK: - The old mistakes

    func testCodexAndCursorSubagentStopsDoNotEndTheSession() {
        for (kind, prompt, stop) in [(AgentKind.codex, "UserPromptSubmit", "SubagentStop"),
                                     (.cursor, "beforeSubmitPrompt", "subagentStop")] {
            let store = SessionStore()
            store.apply(event(prompt, kind: kind), now: at(0))
            store.apply(event(stop, agent: "x", kind: kind), now: at(5))
            XCTAssertEqual(store.session(id: "s1")?.state, .working, "\(kind)")
        }
    }

    func testCursorSubagentConversationsFileUnderTheirParent() {
        let json = #"{"conversation_id":"child","parent_conversation_id":"parent","hook_event_name":"preToolUse","tool_name":"Shell"}"#
        let ev = CursorHookPayload.decode(from: Data(json.utf8))?.makeEvent(now: t0)
        XCTAssertEqual(ev?.sessionId, "parent")
        XCTAssertEqual(ev?.subagentId, "child")
    }

    // MARK: - The notch

    func testTheNotchCountsSubagentsAcrossSessions() {
        var a = AgentSession(id: "a", agentKind: .claude, state: .working, source: .hook, updatedAt: t0)
        a.subagents = ["x": t0, "y": t0]
        var b = AgentSession(id: "b", agentKind: .cursor, state: .working, source: .hook, updatedAt: t0)
        b.subagents = ["z": t0]
        let summary = NotchLayout.agentSummary(for: [a, b])
        XCTAssertEqual(summary?.active, 2, "sessions, not subagents")
        XCTAssertEqual(summary?.subagents, 3)
    }

    // MARK: - A turn ended by an API error

    func testTheLimitEndsTheSessionAndEveryOneOfItsSubagentsAtOnce() {
        // 52 background agents, all dead at the limit, most of them silent.
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        for n in 0..<52 { store.apply(event("SubagentStart", agent: "a\(n)"), now: at(1)) }
        store.apply(event("Stop"), now: at(2))
        let s = store.apply(event("StopFailure", failure: "rate_limit"), now: at(30))!
        XCTAssertEqual(s.state, .done, "done now — no fifteen minutes of waiting on the dead")
        XCTAssertEqual(s.activeSubagents, 0)
        XCTAssertFalse(s.isWaitingOnSubagents)
        XCTAssertTrue(store.prune(now: at(60)).isEmpty, "and not announced a second time by the clock")
    }

    func testAnyOtherAPIErrorLeavesItWithYou() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        let s = store.apply(event("StopFailure", failure: "overloaded"), now: at(5))!
        XCTAssertEqual(s.state, .waiting, "the work did not finish; retrying is up to you")
        XCTAssertEqual(s.message?.contains("overloaded"), true)
    }

    func testASubagentKilledByAnErrorIsNoLongerCounted() {
        let store = SessionStore()
        store.apply(event("UserPromptSubmit"), now: at(0))
        store.apply(event("SubagentStart", agent: "a1"), now: at(1))
        store.apply(event("Stop"), now: at(2))
        XCTAssertEqual(Subagents.signal(for: event("StopFailure", agent: "a1", failure: "rate_limit")),
                       .stopped("a1"))
        store.apply(event("StopFailure", agent: "a1", failure: "rate_limit"), now: at(20))
        XCTAssertEqual(store.session(id: "s1")?.activeSubagents, 0)
        XCTAssertEqual(store.prune(now: at(20 + Subagents.finishGrace)).count, 1)
    }

    func testTheFailureReasonIsReadAndAnOddShapeDoesNotCostTheEvent() {
        let plain = #"{"session_id":"s","hook_event_name":"StopFailure","error":"rate_limit"}"#
        XCTAssertEqual(ClaudeHookPayload.decode(from: Data(plain.utf8))?.makeEvent(now: t0)?.failure, "rate_limit")
        let object = #"{"session_id":"s","hook_event_name":"PostToolUseFailure","error":{"message":"x"}}"#
        let ev = ClaudeHookPayload.decode(from: Data(object.utf8))?.makeEvent(now: t0)
        XCTAssertNotNil(ev, "an error object elsewhere must not drop the event")
        XCTAssertNil(ev?.failure)
    }
}
