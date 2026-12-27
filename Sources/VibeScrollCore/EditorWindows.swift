import Foundation

/// Which editor windows have Claude Code up and running in them.
///
/// The Claude Code extension leaves a lock file per window naming the folders
/// open in it, written once it has started. That makes it the sign that a
/// link to a session will be answered: sent to a window still loading, or one
/// whose folder has not been trusted yet, the link is lost.
public enum EditorWindows {
    private struct Lock: Decodable {
        let pid: Int32
        let workspaceFolders: [String]
    }

    public static func hasClaude(in folder: String,
                                 locks directory: String = NSHomeDirectory() + "/.claude/ide") -> Bool {
        let wanted = resolved(folder)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return files.contains { file in
            guard file.hasSuffix(".lock"),
                  let data = FileManager.default.contents(atPath: directory + "/" + file),
                  let lock = try? JSONDecoder().decode(Lock.self, from: data),
                  // One left by an editor that crashed says nothing.
                  lock.pid > 0, kill(lock.pid, 0) == 0 else { return false }
            return lock.workspaceFolders.contains { resolved($0) == wanted }
        }
    }

    private static func resolved(_ path: String) -> String {
        ProjectPath.normalize(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
    }
}
