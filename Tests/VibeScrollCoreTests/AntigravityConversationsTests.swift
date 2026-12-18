import SQLite3
import XCTest
@testable import VibeScrollCore

final class AntigravityConversationsTests: XCTestCase {
    private var path: String!

    override func setUp() {
        path = NSTemporaryDirectory() + "agy-\(UUID().uuidString).db"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        // The columns that matter, shaped as Antigravity's own table is.
        let sql = """
            CREATE TABLE conversation_summaries (conversation_id text PRIMARY KEY,
              title text NOT NULL DEFAULT "", workspace_uris text NOT NULL DEFAULT "");
            INSERT INTO conversation_summaries VALUES ('named', 'AWS CLI Credentials Check', '');
            INSERT INTO conversation_summaries VALUES ('untitled', '  ', '');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: path)
    }

    func testReadsTheConversationTitle() {
        XCTAssertEqual(AntigravityConversations.title(conversationId: "named", databasePath: path),
                       "AWS CLI Credentials Check")
    }

    func testNoTitleYetIsNilSoTheCallerAsksAgain() {
        XCTAssertNil(AntigravityConversations.title(conversationId: "untitled", databasePath: path),
                     "blank is not a name")
        XCTAssertNil(AntigravityConversations.title(conversationId: "unknown", databasePath: path))
        XCTAssertNil(AntigravityConversations.title(conversationId: "", databasePath: path))
    }

    func testAMissingDatabaseIsNilNotACrash() {
        XCTAssertNil(AntigravityConversations.title(conversationId: "named",
                                                    databasePath: path + ".absent"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".absent"),
                       "read-only: never creates the file it was pointed at")
    }

    func testASessionIsNamedByItsFolderThenItsTitle() {
        var session = AgentSession(id: "2fa59465", agentKind: .antigravity, state: .working,
                                   source: .hook, updatedAt: Date())
        XCTAssertNil(session.displayName, "never the raw conversation id")
        session.title = "AWS CLI Credentials Check"
        XCTAssertEqual(session.displayName, "AWS CLI Credentials Check")
        session.project = "/Users/me/code/vibeScroll"
        XCTAssertEqual(session.displayName, "vibeScroll", "a folder, when there is one, as before")
    }
}
