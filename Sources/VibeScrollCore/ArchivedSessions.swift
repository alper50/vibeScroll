import Foundation
import SQLite3

/// The Claude Code sessions put away in an editor's session history.
///
/// Archiving — which is also what removing one from the history does — marks
/// nothing in the session itself: the extension keeps a list of ids in the
/// editor's own state database. Only the extension's entry is read, and only
/// that list from it. Read-only, one query, closed again.
public enum ArchivedSessions {
    /// Every editor the extension runs in keeps a list of its own.
    public static var defaultDatabasePaths: [String] {
        ["Code", "Code - Insiders", "Cursor", "Windsurf"].map {
            NSHomeDirectory() + "/Library/Application Support/\($0)/User/globalStorage/state.vscdb"
        }
    }

    public static func ids(databasePaths: [String] = defaultDatabasePaths) -> Set<String> {
        databasePaths.reduce(into: []) { $0.formUnion(ids(in: $1)) }
    }

    private static func ids(in path: String) -> [String] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

        var statement: OpaquePointer?
        // Editors have written the key in both cases.
        let sql = "SELECT value FROM ItemTable WHERE key IN ('Anthropic.claude-code', 'anthropic.claude-code')"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var found: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 0),
                  let json = try? JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any]
            else { continue }
            found += json["hiddenSessionIds"] as? [String] ?? []
        }
        return found
    }

    /// Whether to leave a session out of the list. One that is working or
    /// waiting on the user stays, archived or not: it is still news.
    public static func hides(_ session: AgentSession, archived: Set<String>) -> Bool {
        archived.contains(session.id) && session.state != .working && session.state != .waiting
    }
}
