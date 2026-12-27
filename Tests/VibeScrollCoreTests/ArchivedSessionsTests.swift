import SQLite3
import XCTest
@testable import VibeScrollCore

final class ArchivedSessionsTests: XCTestCase {
    func testReadsTheExtensionsListAndNothingElse() throws {
        let path = NSTemporaryDirectory() + "vibescroll-\(UUID().uuidString).vscdb"
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE ItemTable (key TEXT UNIQUE, value BLOB);
            INSERT INTO ItemTable VALUES ('Anthropic.claude-code', '{"hiddenSessionIds":["a","b"],"x":1}');
            INSERT INTO ItemTable VALUES ('someone.else', '{"hiddenSessionIds":["c"]}');
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertEqual(ArchivedSessions.ids(databasePaths: [path, "/nowhere"]), ["a", "b"])
    }

    func testAnArchivedSessionIsHiddenUnlessItIsAtWork() {
        func session(_ id: String, _ state: AgentState) -> AgentSession {
            AgentSession(id: id, agentKind: .claude, state: state, source: .hook, updatedAt: Date())
        }
        XCTAssertTrue(ArchivedSessions.hides(session("a", .idle), archived: ["a"]))
        XCTAssertFalse(ArchivedSessions.hides(session("a", .working), archived: ["a"]))
        XCTAssertFalse(ArchivedSessions.hides(session("b", .idle), archived: ["a"]))
    }
}
