import Foundation
import SQLite3

/// Reads what Antigravity itself knows about a conversation.
///
/// Antigravity's hook payload carries the conversation id and, when the
/// conversation is attached to one, its workspace folders — but a
/// conversation started outside a workspace has none, and then a session row
/// has nothing to call it by. Antigravity keeps a title for every
/// conversation in its own summaries database (the one its conversation list
/// is drawn from), so that title is the session's name.
///
/// Opened read-only, one query, closed again. The database is in WAL mode
/// and Antigravity is writing to it while it runs; a read-only connection is
/// what SQLite provides for exactly that, and never blocks the writer.
public enum AntigravityConversations {
    /// Where Antigravity keeps its conversation summaries.
    public static var defaultDatabasePath: String {
        (NSHomeDirectory() as NSString)
            .appendingPathComponent(".gemini/antigravity/conversation_summaries.db")
    }

    /// The conversation's title, or `nil` while it has none yet — Antigravity
    /// names a conversation a moment after it starts, so a caller asking too
    /// early should ask again rather than remember the miss.
    public static func title(conversationId: String, databasePath: String = defaultDatabasePath) -> String? {
        guard !conversationId.isEmpty, FileManager.default.fileExists(atPath: databasePath) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        // A busy writer is waited on briefly rather than failing the read.
        sqlite3_busy_timeout(db, 200)

        var statement: OpaquePointer?
        let sql = "SELECT title FROM conversation_summaries WHERE conversation_id = ? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, conversationId, -1, transient)

        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        let title = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
}
