import Foundation

/// Copying a Claude Code session: the same conversation so far, under a new
/// id, free to go its own way. The original is not touched.
public enum SessionFork {

    /// The command that makes the copy.
    ///
    /// Claude Code forks when it resumes, which normally means sending a
    /// message. `/rename` is handled without asking the model anything, so
    /// the fork is written to disk, already named, and costs no quota.
    /// Hooks are off: this process lives for a fraction of a second, and
    /// would otherwise come and go in the session list.
    public static func arguments(parentID: String, forkID: String, name: String) -> [String] {
        ["-p", "/rename \(name)",
         "--resume", parentID, "--fork-session", "--session-id", forkID,
         "--settings", #"{"disableAllHooks":true}"#, "--strict-mcp-config"]
    }

    /// Makes the copy and returns where its transcript is, or `nil` if it did
    /// not come to be. `source` is a session's id, or the path of a transcript
    /// from anywhere. Blocks for the fraction of a second it takes.
    public static func run(source: String, forkID: String, name: String, entrypoint: String?,
                           directory: String, executable: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments(parentID: source, forkID: forkID, name: name)
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDE_CODE_ENTRYPOINT"] = entrypoint
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: deadline)
        process.waitUntilExit()
        deadline.cancel()
        // Judged by the file, which is what gets opened next, as well as the
        // exit code.
        return process.terminationStatus == 0 ? transcript(of: forkID) : nil
    }

    /// Finds a session's transcript by its id. How a folder's path becomes
    /// the name of its folder in there is Claude Code's business.
    static func transcript(of id: String) -> String? {
        let config = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] ?? NSHomeDirectory() + "/.claude"
        let projects = config + "/projects"
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: projects)) ?? []
        return folders.lazy.map { "\(projects)/\($0)/\(id).jsonl" }
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The command that carries on with a session in a terminal.
    public static func resumeCommand(executable: String, sessionID: String, directory: String) -> String {
        "cd \(shellQuoted(directory)) && \(shellQuoted(executable)) --resume \(shellQuoted(sessionID))"
    }

    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// "Login bug" → "Login bug (fork)", then "(fork 2)", whichever of the
    /// family is forked.
    public static func name(for original: String, taken: Set<String>) -> String {
        let base = original.replacingOccurrences(
            of: #" \(fork( \d+)?\)$"#, with: "", options: .regularExpression)
        let stem = String(base.prefix(SessionTitle.maxLength - 12))
        var candidate = "\(stem) (fork)"
        var n = 2
        while taken.contains(candidate) || candidate == original {
            candidate = "\(stem) (fork \(n))"
            n += 1
        }
        return candidate
    }

    /// What started the session at `path` — `claude-vscode`, `cli`. Handed on
    /// to the fork: written by a scripted run, it would be marked as one, and
    /// Claude Code's history hides those.
    public static func entrypoint(at path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 262_144
        try? handle.seek(toOffset: size > window ? size - window : 0)
        let text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        guard let key = text.range(of: #""entrypoint":""#, options: .backwards) else { return nil }
        let value = text[key.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return value.isEmpty ? nil : String(value)
    }
}

/// Which session came from which. Claude Code does not write it down for a
/// fork made this way, so vibeScroll does.
public struct ForkRecord: Codable, Equatable, Sendable {
    public let id: String
    public let parentID: String
    public let name: String
    public let directory: String
    public let createdAt: Date

    public init(id: String, parentID: String, name: String, directory: String, createdAt: Date) {
        self.id = id
        self.parentID = parentID
        self.name = name
        self.directory = directory
        self.createdAt = createdAt
    }
}

/// The record of forks: one JSON object a line, only ever added to.
public enum ForkLog {
    public static var defaultPath: String { VibeScrollPaths.baseDir + "/forks.jsonl" }

    public static func append(_ record: ForkRecord, path: String = defaultPath) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(record)
        line.append(UInt8(ascii: "\n"))
        if !FileManager.default.fileExists(atPath: path) {
            try FileManager.default.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try line.write(to: URL(fileURLWithPath: path))
            return
        }
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    /// Every fork on record, oldest first. A damaged line is skipped.
    public static func load(path: String = defaultPath) -> [ForkRecord] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: UInt8(ascii: "\n")).compactMap {
            try? decoder.decode(ForkRecord.self, from: $0)
        }
    }
}
