import XCTest
@testable import VibeScrollCore

final class AntigravityUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func model(_ label: String, _ quota: [String: Any]?) -> [String: Any] {
        var model: [String: Any] = ["label": label, "modelOrAlias": ["model": "MODEL_X"]]
        if let quota { model["quotaInfo"] = quota }
        return model
    }

    private func status(_ models: [[String: Any]]) -> [String: Any] {
        // Shaped as the real response is, name and email included — to show
        // they are not what the parser reads.
        ["userStatus": ["name": "Someone", "email": "someone@example.com",
                        "cascadeModelConfigData": ["clientModelConfigs": models]]]
    }

    func testModelsSharingAPoolAreOneWindowNamedAfterTheirFamily() throws {
        let gemini: [String: Any] = ["remainingFraction": 0.7737974, "resetTime": "2026-12-18T18:33:56Z"]
        let claude: [String: Any] = ["remainingFraction": 1, "resetTime": "2026-12-18T21:15:20Z"]
        let snapshot = try XCTUnwrap(AntigravityUsageParser.parse(status([
            model("Gemini 4 Neon (High)", gemini),
            model("Gemini 4 Carbon", gemini),
            model("Orchestrator", gemini),
            model("Claude Opus 5.5 (Thinking)", claude),
            model("Claude Sonnet 5.5", claude),
        ]), now: now))
        XCTAssertEqual(snapshot.provider, "antigravity")
        XCTAssertEqual(snapshot.windows.map(\.kind), ["gemini", "claude"],
                       "two pools, not five models; Orchestrator rides in Gemini's")
        XCTAssertEqual(snapshot.windows.map(\.label), ["Gemini", "Claude"])
        XCTAssertEqual(snapshot.windows.map(\.percentUsed), [23, 0], "used, rounded: 22.6 is 23")
        XCTAssertEqual(snapshot.windows[0].resetsAt, ISO8601DateFormatter().date(from: "2026-12-18T18:33:56Z"))
        XCTAssertEqual(snapshot.tightest?.kind, "gemini")
    }

    func testASpentPoolSendsNoFractionAndReadsAsFull() throws {
        // The wire format leaves zero values out, so an exhausted pool has a
        // reset time and nothing else.
        let snapshot = try XCTUnwrap(AntigravityUsageParser.parse(status([
            model("Gemini 4 Neon", ["resetTime": "2026-12-18T18:33:56Z"]),
        ]), now: now))
        XCTAssertEqual(snapshot.windows.first?.percentUsed, 100)
        XCTAssertTrue(snapshot.isExhausted)
    }

    func testNoQuotaAnywhereIsNoReading() {
        XCTAssertNil(AntigravityUsageParser.parse(status([model("Gemini 4 Neon", nil)]), now: now))
        XCTAssertNil(AntigravityUsageParser.parse(status([]), now: now))
        XCTAssertNil(AntigravityUsageParser.parse(["userStatus": [:]], now: now))
        XCTAssertNil(AntigravityUsageParser.parse([:], now: now))
    }

    func testTwoPoolsOfOneFamilyStayApart() throws {
        let snapshot = try XCTUnwrap(AntigravityUsageParser.parse(status([
            model("Gemini 4 Neon", ["remainingFraction": 0.5, "resetTime": "a"]),
            model("Gemini 4 Flash", ["remainingFraction": 0.9, "resetTime": "b"]),
        ]), now: now))
        XCTAssertEqual(snapshot.windows.map(\.kind), ["gemini", "gemini_2"])
    }

    // MARK: - Discovery

    func testReadsTheDiscoveryFile() throws {
        let data = Data(#"{"pid":45148,"httpsPort":49184,"httpPort":49185,"lsVersion":"2.41.3","csrfToken":"t0k"}"#.utf8)
        let hub = try XCTUnwrap(AntigravityHub.parse(data))
        XCTAssertEqual(hub, AntigravityHub(pid: 45148, httpsPort: 49184, csrfToken: "t0k"))
        XCTAssertTrue(AntigravityHub.isDiscoveryFile("hub_49185.json"))
        XCTAssertFalse(AntigravityHub.isDiscoveryFile("hub_49185.json.tmp"))
    }

    func testAnIncompleteDiscoveryFileIsIgnored() {
        XCTAssertNil(AntigravityHub.parse(Data(#"{"pid":1,"httpsPort":49184}"#.utf8)), "no token")
        XCTAssertNil(AntigravityHub.parse(Data(#"{"pid":1,"httpsPort":0,"csrfToken":"t"}"#.utf8)))
        XCTAssertNil(AntigravityHub.parse(Data("not json".utf8)))
    }

    func testTheRequestGoesToLoopbackOnly() {
        let request = AntigravityHub(pid: 1, httpsPort: 49184, csrfToken: "t0k").statusRequest
        XCTAssertEqual(request.url?.host, "127.0.0.1")
        XCTAssertEqual(request.url?.port, 49184)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Codeium-Csrf-Token"), "t0k")
    }

    // MARK: - The footer

    private func session(_ kind: AgentKind) -> AgentSession {
        AgentSession(id: UUID().uuidString, agentKind: kind, state: .working, source: .hook, updatedAt: now)
    }

    private func reading(_ provider: String, _ name: String, _ windows: [(String, Int)]) -> QuotaSnapshot {
        QuotaSnapshot(provider: provider, displayName: name,
                      windows: windows.map {
                          QuotaWindow(kind: $0.0, percentUsed: $0.1, severity: .normal, resetsAt: nil, isActive: true)
                      }, checkedAt: now)
    }

    func testBothReadingsOnScreenAreEachNamed() {
        let summaries = QuotaSummary.summarise(
            sessions: [session(.claude), session(.antigravity), session(.codex)],
            snapshots: [reading("claude", "Claude", [("session", 62), ("weekly_all", 40)]),
                        reading("antigravity", "Antigravity", [("gemini", 23), ("claude", 0)])])
        XCTAssertEqual(summaries.map(\.attribution), ["Claude", "Antigravity"])
        XCTAssertEqual(summaries.map { $0.windows.map(\.label) }, [["Session"], ["Gemini"]],
                       "one window each, so the line still fits")
        XCTAssertEqual(summaries.map(\.untrackedCount), [1, 1], "only Codex is untracked")
    }

    func testAReadingWithNobodyOfItsOwnOnScreenStaysOut() {
        let summaries = QuotaSummary.summarise(
            sessions: [session(.claude)],
            snapshots: [reading("claude", "Claude", [("session", 62)]),
                        reading("antigravity", "Antigravity", [("gemini", 23)])])
        XCTAssertEqual(summaries.count, 1)
        XCTAssertNil(summaries.first?.attribution, "an all-Claude list, as before")
        XCTAssertEqual(QuotaSummary.coveredKinds(provider: "antigravity"), [.antigravity],
                       "Antigravity's Claude pool is Antigravity's, not Claude Code's")
    }
}
