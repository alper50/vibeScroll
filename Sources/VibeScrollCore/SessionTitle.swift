import Foundation

/// The name of a Claude Code session, as its transcript records it.
///
/// Claude Code writes a session's name into the transcript as a line of its
/// own: `custom-title` when somebody named it (`/rename`, or the editor's tab
/// menu), `ai-title` when Claude did. Each rename adds another line, so the
/// last one is the name; a name somebody chose beats a generated one wherever
/// the two are.
public enum SessionTitle {
    /// How much of the end of a transcript is searched. Claude Code repeats
    /// the name as it goes, so the current one is near the end; a transcript
    /// itself can run to 150 MB.
    static let tailBytes: UInt64 = 2_097_152
    static let headBytes = 65_536
    static let maxLength = 80

    /// The name in the transcript at `path`, or `nil` if it has none.
    public static func name(at path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > tailBytes ? size - tailBytes : 0)
        let tail = handle.readDataToEndOfFile()
        if let name = name(in: tail, type: "custom-title", key: "customTitle") { return name }

        var head = Data()
        if size > tailBytes {
            try? handle.seek(toOffset: 0)
            head = handle.readData(ofLength: headBytes)
            if let name = name(in: head, type: "custom-title", key: "customTitle") { return name }
        }
        return name(in: tail, type: "ai-title", key: "aiTitle")
            ?? name(in: head, type: "ai-title", key: "aiTitle")
    }

    /// The last line of `type` in `data`. Found by its marker first: parsing
    /// every line of two megabytes to find one would be most of the cost.
    private static func name(in data: Data, type: String, key: String) -> String? {
        let marker = Data("\"\(type)\"".utf8)
        var end = data.endIndex
        while let hit = data.range(of: marker, options: .backwards, in: data.startIndex..<end) {
            let newline = UInt8(ascii: "\n")
            let start = data[..<hit.lowerBound].lastIndex(of: newline).map { $0 + 1 } ?? data.startIndex
            let stop = data[hit.upperBound...].firstIndex(of: newline) ?? data.endIndex
            // Also skips a message that merely quotes the marker.
            if let json = try? JSONSerialization.jsonObject(with: data[start..<stop]) as? [String: Any],
               json["type"] as? String == type,
               let name = (json[key] as? String).flatMap(clean) {
                return name
            }
            end = start
        }
        return nil
    }

    /// A typed name made fit to store: one line, trimmed, not endless.
    /// `nil` when nothing is left.
    public static func clean(_ raw: String) -> String? {
        let line = raw.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(maxLength))
    }

    /// Names a session by adding the line Claude Code adds itself.
    ///
    /// Appended, never rewritten: a running session is writing to the same
    /// file, and an append of one short line cannot disturb it. Running
    /// `/rename` through the CLI instead would put a second process on a live
    /// conversation, and leave the command in it.
    public static func rename(at path: String, sessionID: String, to name: String) throws {
        let record = ["type": "custom-title", "customTitle": name, "sessionId": sessionID]
        var line = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
        line.append(UInt8(ascii: "\n"))

        let descriptor = open(path, O_RDWR | O_APPEND)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // A last line still being written would swallow ours.
        let size = try handle.seekToEnd()
        if size > 0 {
            try handle.seek(toOffset: size - 1)
            if try handle.read(upToCount: 1)?.first != UInt8(ascii: "\n") {
                line.insert(UInt8(ascii: "\n"), at: 0)
            }
        }
        try handle.write(contentsOf: line)
    }
}
