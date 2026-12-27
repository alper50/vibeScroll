import XCTest
@testable import VibeScrollCore

final class SessionForkTests: XCTestCase {
    private var directory = ""

    override func setUpWithError() throws {
        directory = NSTemporaryDirectory() + "vibescroll-fork-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: directory) }

    private func transcript(_ text: String) throws -> String {
        let path = directory + "/\(UUID().uuidString).jsonl"
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    // MARK: - Names

    func testTheLastCustomTitleWins() throws {
        let path = try transcript("""
        {"type":"custom-title","customTitle":"old","sessionId":"s"}
        {"type":"custom-title","customTitle":"Giriş hatası","sessionId":"s"}
        {"type":"ai-title","aiTitle":"generated","sessionId":"s"}

        """)
        XCTAssertEqual(SessionTitle.name(at: path), "Giriş hatası")
    }

    func testAGeneratedTitleServesUntilThereIsAChosenOne() throws {
        let path = try transcript(#"{"type":"ai-title","aiTitle":"Fix login","sessionId":"s"}"# + "\n")
        XCTAssertEqual(SessionTitle.name(at: path), "Fix login")
    }

    func testAMessageQuotingTheMarkerIsNotAName() throws {
        let path = try transcript("""
        {"type":"custom-title","customTitle":"real","sessionId":"s"}
        {"type":"user","message":{"content":"look: {\\"type\\":\\"custom-title\\",\\"customTitle\\":\\"fake\\"}"}}
        {"type":"user","kind":"custom-title","customTitle":"fake"}

        """)
        XCTAssertEqual(SessionTitle.name(at: path), "real")
    }

    func testANameAtTheStartOfALongTranscriptIsFound() throws {
        let filler = String(repeating: #"{"type":"user","x":"ğğğğğğğğğğ"}"# + "\n", count: 80_000)
        let path = try transcript(#"{"type":"custom-title","customTitle":"early","sessionId":"s"}"# + "\n" + filler)
        XCTAssertEqual(SessionTitle.name(at: path), "early")
    }

    func testRenamingAppendsAndLeavesTheRestAlone() throws {
        // No trailing newline: a line may still be on its way in.
        let original = #"{"type":"user","message":"hi"}"#
        let path = try transcript(original)
        try SessionTitle.rename(at: path, sessionID: "s", to: #"a "quoted" / adı"#)
        try SessionTitle.rename(at: path, sessionID: "s", to: "second")
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(original + "\n"))
        XCTAssertEqual(text.split(separator: "\n").count, 3)
        XCTAssertTrue(text.hasSuffix("\n"))
        XCTAssertEqual(SessionTitle.name(at: path), "second")
    }

    func testRenamingNeverCreatesATranscript() {
        let path = directory + "/missing.jsonl"
        XCTAssertThrowsError(try SessionTitle.rename(at: path, sessionID: "s", to: "x"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testTypedNamesAreCleaned() {
        XCTAssertEqual(SessionTitle.clean("  a\nb "), "a b")
        XCTAssertNil(SessionTitle.clean(" \n "))
        XCTAssertEqual(SessionTitle.clean(String(repeating: "x", count: 200))?.count, SessionTitle.maxLength)
    }

    // MARK: - Forks

    func testForkNamesCountUpWithinAFamily() {
        XCTAssertEqual(SessionFork.name(for: "Login", taken: []), "Login (fork)")
        XCTAssertEqual(SessionFork.name(for: "Login", taken: ["Login (fork)"]), "Login (fork 2)")
        XCTAssertEqual(SessionFork.name(for: "Login (fork)", taken: ["Login (fork)"]), "Login (fork 2)")
        XCTAssertEqual(SessionFork.name(for: "Login (fork 2)", taken: ["Login (fork)", "Login (fork 2)"]),
                       "Login (fork 3)")
    }

    func testTheCopyNeitherAsksTheModelNorRunsHooks() {
        let arguments = SessionFork.arguments(parentID: "p", forkID: "f", name: "n (fork)")
        XCTAssertEqual(arguments[1], "/rename n (fork)")
        XCTAssertTrue(arguments.contains("--fork-session"))
        XCTAssertTrue(arguments.contains(#"{"disableAllHooks":true}"#))
    }

    func testTheTerminalCommandSurvivesAwkwardFolders() {
        XCTAssertEqual(
            SessionFork.resumeCommand(executable: "/x/claude", sessionID: "id", directory: "/a/it's $HOME"),
            #"cd '/a/it'\''s $HOME' && '/x/claude' --resume 'id'"#)
    }

    func testTheEntrypointIsHandedOn() throws {
        let path = try transcript(#"{"type":"user","entrypoint":"claude-vscode","x":1}"# + "\n")
        XCTAssertEqual(SessionFork.entrypoint(at: path), "claude-vscode")
        XCTAssertNil(SessionFork.entrypoint(at: try transcript("{}\n")))
    }

    func testTheLogKeepsEveryForkAndSkipsDamage() throws {
        let path = directory + "/sub/forks.jsonl"
        let first = ForkRecord(id: "f1", parentID: "p", name: "a (fork)", directory: "/a",
                               createdAt: Date(timeIntervalSince1970: 1_000))
        let second = ForkRecord(id: "f2", parentID: "f1", name: "a (fork 2)", directory: "/a",
                                createdAt: Date(timeIntervalSince1970: 2_000))
        try ForkLog.append(first, path: path)
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        try handle.seekToEnd(); try handle.write(contentsOf: Data("not json\n".utf8)); try handle.close()
        try ForkLog.append(second, path: path)
        XCTAssertEqual(ForkLog.load(path: path), [first, second])
    }

    // MARK: - Links and rows

    func testTheSessionLinkTakesOnlyASessionID() {
        let id = "c7a5d4dd-fa78-413d-b9ac-8f45d00a49ec"
        XCTAssertEqual(EditorLink.claudeSessionURL(bundleID: "com.microsoft.VSCode", sessionID: id)?.absoluteString,
                       "vscode://anthropic.claude-code/open?session=\(id)")
        XCTAssertNil(EditorLink.claudeSessionURL(bundleID: "com.microsoft.VSCode", sessionID: "x&prompt=hi"))
        XCTAssertNil(EditorLink.claudeSessionURL(bundleID: "com.apple.Terminal", sessionID: id))
        XCTAssertNil(EditorLink.claudeSessionURL(bundleID: nil, sessionID: id))
    }

    func testTwoSessionsInOneFolderAreToldApartByName() {
        var session = AgentSession(id: "a", agentKind: .claude, project: "/x/app", title: "Login",
                                   state: .working, source: .hook, updatedAt: Date())
        XCTAssertEqual(session.projectName, "app")
        XCTAssertEqual(session.ownName, "Login")
        session.title = "app"
        XCTAssertNil(session.ownName)
        session.title = ""
        XCTAssertNil(session.ownName)
    }

    func testTheProjectShownDoesNotFollowTheAgentIntoASubfolder() {
        let session = AgentSession(id: "a", agentKind: .claude, project: "/x/app/packages/web",
                                   workspace: "/x/app", state: .working, source: .hook, updatedAt: Date())
        XCTAssertEqual(session.projectName, "app")
        XCTAssertEqual(session.displayName, "app")
    }

    func testAntigravityRenameStaysOnLoopbackAndMerges() throws {
        let hub = AntigravityHub(pid: 1, httpsPort: 4242, csrfToken: "t")
        let request = hub.renameRequest(conversationID: "c", title: "Yeni ad")
        XCTAssertEqual(request.url?.host, "127.0.0.1")
        XCTAssertEqual(request.url?.lastPathComponent, "UpdateConversationAnnotations")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        XCTAssertEqual(body["cascadeId"] as? String, "c")
        XCTAssertEqual(body["mergeAnnotations"] as? Bool, true)
        XCTAssertEqual((body["annotations"] as? [String: String])?["title"], "Yeni ad")
    }
}
