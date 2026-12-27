import XCTest
@testable import VibeScrollCore

final class NotchLayoutTests: XCTestCase {

    // MARK: - Geometry

    func testTheIslandIsTheNotchPlusTwoWings() {
        let notch = 185.0
        XCTAssertEqual(NotchLayout.islandWidth(notchWidth: notch),
                       notch + 2 * (NotchLayout.wing + NotchLayout.edgeInset))
    }

    func testOpeningPopsOutALittleOnEachSide() {
        for notch in [150.0, 185.0, 230.0] {
            let closed = NotchLayout.islandWidth(notchWidth: notch)
            let open = NotchLayout.openWidth(notchWidth: notch)
            XCTAssertEqual(open - closed, NotchLayout.openOutset * 2)
            XCTAssertLessThan(open - closed, 40, "a pop, not a second panel")
            XCTAssertEqual(NotchLayout.contentWidth(notchWidth: notch) + NotchLayout.sidePadding * 2, open,
                           "pages fill the open island")
        }
    }

    func testAnEmptyWingFoldsIntoTheNotch() {
        let pop = NotchLayout.openOutset
        XCTAssertEqual(NotchLayout.wingInset(state: .collapsed, hasContent: false),
                       pop + NotchLayout.wing + NotchLayout.edgeInset,
                       "nothing to show: no black beside the camera at all")
        XCTAssertEqual(NotchLayout.wingInset(state: .collapsed, hasContent: true), pop,
                       "closed, a side sits in by the pop it opens with")
        XCTAssertEqual(NotchLayout.wingInset(state: .expanded, hasContent: false), 0,
                       "open, the pages need the whole width")
    }

    // MARK: - Who is working

    private func session(_ id: String, _ kind: AgentKind, _ state: AgentState, at seconds: Double) -> AgentSession {
        AgentSession(id: id, agentKind: kind, state: state, source: .hook,
                     updatedAt: Date(timeIntervalSince1970: seconds))
    }

    func testTheAgentWithMostLiveSessionsLeads() {
        let summary = NotchLayout.agentSummary(for: [
            session("1", .cursor, .working, at: 1),
            session("2", .cursor, .waiting, at: 2),
            session("3", .claude, .working, at: 9),
        ])
        XCTAssertEqual(summary?.leader, .cursor, "two Cursor sessions beat one fresher Claude one")
        XCTAssertEqual(summary?.active, 3)
        XCTAssertEqual(summary?.waiting, 1)
        XCTAssertEqual(summary?.breakdown.map(\.kind), [.cursor, .claude])
    }

    func testEachAgentGetsItsOwnChipAndCount() {
        let summary = NotchLayout.agentSummary(for: [
            session("1", .claude, .working, at: 1),
            session("2", .antigravity, .waiting, at: 2),
        ])!
        let wing = NotchLayout.agentWing(for: summary)
        XCTAssertEqual(wing.chips.map(\.kind), [.antigravity, .claude],
                       "one of each, not \"2\" under whichever spoke last")
        XCTAssertEqual(wing.chips.map(\.count), [1, 1])
        XCTAssertEqual(wing.chips.map(\.waiting), [1, 0], "the waiting one is marked on its own chip")
        XCTAssertEqual(wing.overflow, 0)
    }

    func testMoreAgentsThanChipsFoldIntoPlusN() {
        let summary = NotchLayout.agentSummary(for: [
            session("1", .claude, .working, at: 1),
            session("2", .claude, .working, at: 1),
            session("3", .codex, .working, at: 3),
            session("4", .gemini, .working, at: 2),
            session("5", .antigravity, .working, at: 1),
            session("6", .antigravity, .working, at: 1),
        ])!
        let wing = NotchLayout.agentWing(for: summary)
        XCTAssertEqual(wing.chips.count, NotchLayout.maxAgentChips - 1)
        XCTAssertEqual(wing.chips.map(\.kind), [.antigravity, .claude])
        XCTAssertEqual(wing.overflow, 2, "Codex and Gemini, one session each")
        XCTAssertEqual(wing.chips.reduce(0) { $0 + $1.count } + wing.overflow, summary.active,
                       "every live session is counted somewhere")
    }

    func testTheWingFitsItsContentWithNoSpareBlack() {
        func wing(_ kinds: [AgentKind], subagents: Int = 0) -> NotchLayout.AgentWing {
            NotchLayout.AgentWing(
                chips: kinds.map { NotchLayout.AgentCount(kind: $0, count: 1, waiting: 0, subagents: subagents) })
        }
        XCTAssertEqual(NotchLayout.agentWingGrowth(nil), 0)
        let one = NotchLayout.agentWingGrowth(wing([.claude]))
        XCTAssertLessThan(one, 0, "one chip is narrower than the wing: it draws in to it")
        XCTAssertEqual(NotchLayout.wing + one,
                       NotchLayout.agentWingWidth(wing([.claude])) + NotchLayout.AgentChip.trailingMargin,
                       "the same margin past the chip as past two")
        let claudeQuota = [NotchLayout.QuotaBadge(
            kind: .claude, window: QuotaWindow(kind: "session", percentUsed: 62, severity: .normal,
                                               resetsAt: nil, isActive: true))]
        XCTAssertEqual(NotchLayout.wing + NotchLayout.quotaWingGrowth(claudeQuota),
                       NotchLayout.quotaWingWidth(claudeQuota) + NotchLayout.AgentChip.trailingMargin,
                       "the quota wing ends the same margin past its chip")
        XCTAssertEqual(NotchLayout.quotaWingGrowth([]), 0)
        XCTAssertEqual(NotchLayout.wingInset(state: .expanded, hasContent: true, growth: one), 0,
                       "a drawn-in wing still opens to the full width")
        XCTAssertLessThan(NotchLayout.wingInset(state: .collapsed, hasContent: true, growth: one),
                          NotchLayout.wingInset(state: .collapsed, hasContent: false),
                          "drawn in, but not folded away")
        let two = NotchLayout.agentWingGrowth(wing([.claude, .antigravity]))
        let three = NotchLayout.agentWingGrowth(wing([.claude, .antigravity, .gemini], subagents: 3))
        XCTAssertGreaterThan(two, 0)
        XCTAssertGreaterThan(three, two)
        XCTAssertLessThanOrEqual(three, NotchLayout.maxAgentWingGrowth,
                                 "three chips with subagents each still fit the window")
        XCTAssertEqual(NotchLayout.agentWingWidth(wing([.claude, .antigravity, .gemini], subagents: 3))
                       + NotchLayout.AgentChip.trailingMargin - NotchLayout.wing, three,
                       "the widest common case is not clipped by the cap")
    }

    func testSubagentsStayWithTheAgentTheyBelongTo() {
        func live(_ id: String, _ kind: AgentKind, subagents: Int) -> AgentSession {
            var s = session(id, kind, .working, at: 1)
            s.subagents = Dictionary(uniqueKeysWithValues: (0..<subagents).map { ("\(id)-\($0)", Date()) })
            return s
        }
        let summary = NotchLayout.agentSummary(for: [
            live("1", .claude, subagents: 2),
            live("2", .claude, subagents: 1),
            live("3", .antigravity, subagents: 0),
        ])!
        let wing = NotchLayout.agentWing(for: summary)
        XCTAssertEqual(wing.chips.map(\.kind), [.claude, .antigravity])
        XCTAssertEqual(wing.chips.map(\.subagents), [3, 0],
                       "Claude's subagents on Claude's chip, none on Antigravity's")
        XCTAssertEqual(summary.subagents, 3)
        XCTAssertGreaterThan(NotchLayout.AgentChip.width(count: 1, subagents: 3),
                             NotchLayout.AgentChip.width(count: 1),
                             "a chip carrying subagents is wider by exactly that")
    }

    func testAGrownWingPushesItsSideOut() {
        let pop = NotchLayout.openOutset
        XCTAssertEqual(NotchLayout.wingInset(state: .collapsed, hasContent: true, growth: 30), pop - 30)
        XCTAssertEqual(NotchLayout.wingInset(state: .expanded, hasContent: true, growth: 30), pop - 30,
                       "opening does not draw a grown side in under its own chips")
        XCTAssertEqual(NotchLayout.wingInset(state: .expanded, hasContent: true, growth: pop / 2), 0,
                       "growth within the pop is already covered by the open width")
        XCTAssertEqual(NotchLayout.wingInset(state: .collapsed, hasContent: false, growth: 30),
                       pop + NotchLayout.wing + NotchLayout.edgeInset, "no agents, no growth")
        let notch = 185.0
        XCTAssertGreaterThanOrEqual(Double(NotchLayout.windowSize(notchWidth: notch, notchHeight: 32).width),
                                    NotchLayout.openWidth(notchWidth: notch) + 2 * NotchLayout.maxAgentWingGrowth,
                                    "the window holds the widest wing without resizing")
    }

    func testFinishedSessionsDoNotCount() {
        let summary = NotchLayout.agentSummary(for: [
            session("1", .cursor, .done, at: 1),
            session("2", .cursor, .idle, at: 2),
            session("3", .claude, .working, at: 3),
        ])
        XCTAssertEqual(summary?.leader, .claude)
        XCTAssertEqual(summary?.active, 1)
        XCTAssertNil(NotchLayout.agentSummary(for: [session("1", .cursor, .done, at: 1)]),
                     "nobody working: the wing folds away")
    }

    func testATieGoesToWhoeverWasHeardFromLast() {
        let summary = NotchLayout.agentSummary(for: [
            session("1", .claude, .working, at: 5),
            session("2", .cursor, .working, at: 8),
        ])
        XCTAssertEqual(summary?.leader, .cursor)
    }

    func testTheClosedIslandShowsTheSessionWindow() {
        let snapshot = QuotaSnapshot(provider: "claude", displayName: "Claude", windows: [
            QuotaWindow(kind: "weekly_all", percentUsed: 80, severity: .warning, resetsAt: nil, isActive: true),
            QuotaWindow(kind: "session", percentUsed: 35, severity: .normal, resetsAt: nil, isActive: true),
        ], checkedAt: Date())
        XCTAssertEqual(NotchLayout.quotaWindow(in: snapshot)?.kind, "session",
                       "the session window, even when the weekly one is fuller")
        XCTAssertNil(NotchLayout.quotaWindow(in: nil), "no reading, nothing to show")
    }

    func testWithoutASessionWindowTheTightestIsShown() {
        let snapshot = QuotaSnapshot(provider: "codex", displayName: "Codex", windows: [
            QuotaWindow(kind: "weekly_all", percentUsed: 40, severity: .normal, resetsAt: nil, isActive: true),
            QuotaWindow(kind: "weekly_opus", percentUsed: 90, severity: .critical, resetsAt: nil, isActive: true),
        ], checkedAt: Date())
        XCTAssertEqual(NotchLayout.quotaWindow(in: snapshot)?.percentUsed, 90)
    }

    func testSwipingStopsAtEitherEnd() {
        XCTAssertEqual(NotchLayout.Page.sessions.neighbour(forward: true), .card)
        XCTAssertEqual(NotchLayout.Page.card.neighbour(forward: false), .sessions)
        XCTAssertNil(NotchLayout.Page.sessions.neighbour(forward: false))
        XCTAssertNil(NotchLayout.Page.tasks.neighbour(forward: true))
    }

    func testPagesAreClampedAndBadMeasurementsFailOpen() {
        let chrome = NotchLayout.tabBarHeight + NotchLayout.bottomPadding
        XCTAssertEqual(NotchLayout.dropHeight(pageHeight: 10), chrome + NotchLayout.singleRowPageHeight)
        XCTAssertEqual(NotchLayout.dropHeight(pageHeight: 5000), chrome + NotchLayout.maxPageHeight)
        XCTAssertEqual(NotchLayout.dropHeight(pageHeight: 150.2), chrome + 151,
                       "rounded up so the last line is never shaved")
        XCTAssertEqual(NotchLayout.dropHeight(pageHeight: .nan), chrome + NotchLayout.maxPageHeight,
                       "too tall is a gap, too short is text cut off")
    }

    func testTheWindowHoldsTheLargestIslandWithoutResizing() {
        let notch = 185.0, top = 32.0
        let size = NotchLayout.windowSize(notchWidth: notch, notchHeight: top)
        XCTAssertGreaterThanOrEqual(Double(size.width), NotchLayout.openWidth(notchWidth: notch))
        XCTAssertGreaterThanOrEqual(Double(size.height),
                                    top + NotchLayout.dropHeight(pageHeight: .infinity))
    }

    func testOpeningLandsOnAWaitingCard() {
        XCTAssertEqual(NotchLayout.openingPage(hasUnreadCard: true, last: .tasks), .card)
        XCTAssertEqual(NotchLayout.openingPage(hasUnreadCard: false, last: .tasks), .tasks)
    }

    func testHoveringAlwaysOpensOnTheSessions() {
        XCTAssertEqual(NotchLayout.openingPage(hasUnreadCard: true, last: .tasks, hovered: true), .sessions,
                       "a waiting card keeps its dot; a glance is for the agents")
        XCTAssertEqual(NotchLayout.openingPage(hasUnreadCard: false, last: .card, hovered: true), .sessions)
    }

    // MARK: - The unread badge

    func testACardArrivingUnseenIsUnread() {
        var inbox = NotchInbox()
        inbox.arrived(cardID: "a", alreadyVisible: false)
        XCTAssertTrue(inbox.hasUnread)
        inbox.viewed()
        XCTAssertFalse(inbox.hasUnread)
    }

    func testACardArrivingInFrontOfTheReaderIsNotUnread() {
        // Next, or a picked show: somebody is already looking at it.
        var inbox = NotchInbox(unreadCardID: "a")
        inbox.arrived(cardID: "b", alreadyVisible: true)
        XCTAssertFalse(inbox.hasUnread)
    }

    func testANewerCardReplacesTheBadgeRatherThanStacking() {
        var inbox = NotchInbox()
        inbox.arrived(cardID: "a", alreadyVisible: false)
        inbox.arrived(cardID: "b", alreadyVisible: false)
        XCTAssertEqual(inbox.unreadCardID, "b", "only the latest card is still there to read")
    }

    func testTheBadgeGoesWithTheCard() {
        var inbox = NotchInbox(unreadCardID: "a")
        inbox.cardChanged(to: "a")
        XCTAssertTrue(inbox.hasUnread, "the same card still being there changes nothing")
        inbox.cardChanged(to: nil)
        XCTAssertFalse(inbox.hasUnread, "dismissed unread: nothing left to point at")
    }

    // MARK: - The quota wing

    private func reading(_ provider: String, _ windows: [(String, Int)]) -> QuotaSnapshot {
        QuotaSnapshot(provider: provider, displayName: provider.capitalized,
                      windows: windows.map {
                          QuotaWindow(kind: $0.0, percentUsed: $0.1, severity: .unknown,
                                      resetsAt: nil, isActive: true)
                      },
                      checkedAt: Date())
    }

    private func live(_ kinds: AgentKind...) -> NotchLayout.AgentSummary? {
        NotchLayout.agentSummary(for: kinds.enumerated().map { index, kind in
            AgentSession(id: "\(index)", agentKind: kind, state: .working, source: .hook, updatedAt: Date())
        })
    }

    func testEachProvidersQuotaWearsItsOwnAgentsIcon() {
        let badges = NotchLayout.quotaBadges(for: [
            reading("claude", [("weekly_all", 40), ("session", 62)]),
            reading("antigravity", [("gemini", 23), ("claude", 0)]),
        ], live: live(.claude, .antigravity))
        XCTAssertEqual(badges.map(\.kind), [.claude, .antigravity], "Claude's first, as given")
        XCTAssertEqual(badges[0].window.kind, "session", "Claude's chip is its session window")
        XCTAssertEqual(badges[1].window.percentUsed, 23,
                       "Antigravity's is its tightest pool: the one that will stop you")
    }

    func testAReadingNoAgentOwnsHasNoChip() {
        XCTAssertEqual(NotchLayout.quotaBadges(for: [reading("someone", [("session", 10)])],
                                               live: live(.claude, .antigravity)), [])
        XCTAssertEqual(NotchLayout.quotaBadges(for: [reading("antigravity", [])],
                                               live: live(.antigravity)), [])
    }

    func testAQuotaShowsOnlyWhileItsAgentHasALiveSession() {
        let readings = [reading("claude", [("session", 62)]), reading("antigravity", [("gemini", 23)])]
        XCTAssertEqual(NotchLayout.quotaBadges(for: readings, live: live(.claude)).map(\.kind), [.claude],
                       "Antigravity open but idle: its quota stays out")
        XCTAssertEqual(NotchLayout.quotaBadges(for: readings, live: live(.antigravity)).map(\.kind),
                       [.antigravity], "and the other way round")
        XCTAssertEqual(NotchLayout.quotaBadges(for: readings, live: live(.codex)), [],
                       "an agent with no reading of its own shows no one else's")
        XCTAssertEqual(NotchLayout.quotaBadges(for: readings, live: nil), [], "nothing running, no quota")
    }

    func testTwoQuotaChipsWidenTheLeftWingWithinTheWindow() {
        let one = NotchLayout.quotaBadges(for: [reading("claude", [("session", 62)])], live: live(.claude))
        let two = NotchLayout.quotaBadges(for: [reading("claude", [("session", 100)]),
                                                reading("antigravity", [("gemini", 100)])],
                                          live: live(.claude, .antigravity))
        XCTAssertGreaterThan(NotchLayout.quotaWingGrowth(two), NotchLayout.quotaWingGrowth(one))
        XCTAssertLessThan(NotchLayout.quotaWingGrowth(two), NotchLayout.maxAgentWingGrowth,
                          "the widest pair, both at 100%, is not clipped by the cap")
        XCTAssertGreaterThan(NotchLayout.QuotaChip.width(percent: 100),
                             NotchLayout.QuotaChip.width(percent: 9), "wider by its digits")
    }
}
