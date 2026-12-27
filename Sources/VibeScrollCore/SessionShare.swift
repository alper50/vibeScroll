import Foundation

/// Handing a Claude Code session to somebody else as one file.
///
/// The file is a zip of a folder: the session's fork, what lies beside it
/// (long command outputs, subagent logs), a few facts about where it came
/// from, and a script. vibeScroll takes the zip as it is; without vibeScroll,
/// the script does the same from a terminal.
///
/// Claude Code does the real work at both ends. It resumes a transcript from
/// any path, so taking a session in is a fork of the file: a new id, the
/// folder set to where it runs, every message as it was.
public enum SessionShare {

    static let transcriptName = "session.jsonl"
    static let infoName = "info.txt"
    static let sidecarName = "session"
    /// What is taken from the folder beside a transcript. The rest of it is
    /// Claude Code's own bookkeeping, which names the session it was made for.
    static let sidecarFolders = ["subagents", "tool-results"]

    /// Where a shared session came from. Read by the script too, hence one
    /// `key=value` a line.
    public struct Info: Equatable, Sendable {
        public var name: String
        /// The repository's `origin`, without any sign-in it carried.
        public var remote: String?
        /// Where in the repository the session ran, "" for its top.
        public var subfolder: String
        public var commit: String?

        public init(name: String, remote: String? = nil, subfolder: String = "", commit: String? = nil) {
            self.name = name
            self.remote = remote
            self.subfolder = subfolder
            self.commit = commit
        }

        public var text: String {
            [("name", name), ("remote", remote ?? ""), ("subfolder", subfolder), ("commit", commit ?? "")]
                .map { key, value in
                    "\(key)=\(value.components(separatedBy: .newlines).joined(separator: " "))\n"
                }
                .joined()
        }

        public init(text: String) {
            var values: [String: String] = [:]
            for line in text.split(whereSeparator: \.isNewline) {
                guard let equals = line.firstIndex(of: "=") else { continue }
                values[String(line[..<equals])] = String(line[line.index(after: equals)...])
            }
            func value(_ key: String) -> String? { values[key].flatMap { $0.isEmpty ? nil : $0 } }
            self.init(name: value("name").flatMap(SessionTitle.clean) ?? "Shared session",
                      remote: value("remote"), subfolder: value("subfolder") ?? "", commit: value("commit"))
        }
    }

    // MARK: - Repositories

    /// `https://user:token@host/x` without the `user:token@`: a password in
    /// the remote is not part of what is being shared.
    public static func withoutCredentials(_ remote: String) -> String {
        remote.replacingOccurrences(of: #"^([a-zA-Z][a-zA-Z0-9+.-]*://)[^/]*@"#, with: "$1",
                                    options: .regularExpression)
    }

    /// Whether two remotes are one repository, however each was cloned.
    public static func sameRepository(_ a: String, _ b: String) -> Bool {
        func key(_ remote: String) -> String {
            var text = remote.trimmingCharacters(in: .whitespacesAndNewlines)
            text = text.replacingOccurrences(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"^[^@/]*@"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: ":", with: "/")
            while text.hasSuffix("/") { text.removeLast() }
            if text.hasSuffix(".git") { text.removeLast(4) }
            return text.lowercased()
        }
        return !key(a).isEmpty && key(a) == key(b)
    }

    /// The folders Claude Code has been used in on this Mac, from its own
    /// settings file. Only the paths are looked at.
    public static func knownProjects(settings path: String = NSHomeDirectory() + "/.claude.json") -> [String] {
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let projects = json["projects"] as? [String: Any] else { return [] }
        return projects.keys.sorted()
    }

    // MARK: - Packing

    /// "Login bug (2)" → "vibescroll-login-bug-2". Plain letters only: it is
    /// typed into a terminal at the other end.
    public static func folderName(for name: String) -> String {
        let plain = name.replacingOccurrences(of: "ı", with: "i")
            .applyingTransform(.toLatin, reverse: false)?
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")) ?? ""
        let words = plain.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let slug = words.joined(separator: "-").prefix(40).trimmingCharacters(in: ["-"])
        return "vibescroll-" + (slug.isEmpty ? "session" : slug)
    }

    /// Makes the zip in `directory` and returns where it is.
    ///
    /// `transcript` is the fork's; `original` is the transcript it was made
    /// from, because a fork leaves the long outputs behind with its parent.
    public static func pack(transcript: String, original: String, info: Info, readme: String,
                            in directory: URL) throws -> URL {
        let fm = FileManager.default
        let folder = directory.appendingPathComponent(folderName(for: info.name))
        let zip = directory.appendingPathComponent(folder.lastPathComponent + ".zip")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }

        try fm.copyItem(atPath: transcript, toPath: folder.appendingPathComponent(transcriptName).path)
        copySidecar(from: (original as NSString).deletingPathExtension,
                    to: folder.appendingPathComponent(sidecarName).path)
        try Data(info.text.utf8).write(to: folder.appendingPathComponent(infoName))
        try Data(readme.utf8).write(to: folder.appendingPathComponent("README.txt"))
        try Data(importScript.utf8).write(to: folder.appendingPathComponent("import.sh"))

        try ditto(["-c", "-k", "--norsrc", "--keepParent", folder.path, zip.path])
        return zip
    }

    // MARK: - Unpacking

    public struct Package: Sendable {
        public let transcript: String
        public let info: Info
        let sidecar: String
    }

    public enum Failure: Error { case notASession, tool(String) }

    /// Opens a shared session: the zip, or the folder it was unzipped to —
    /// Safari unzips on its own. A zip is unpacked into `directory`.
    public static func open(_ url: URL, unpackingInto directory: URL) throws -> Package {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw Failure.notASession }
        var root = url
        if !isFolder.boolValue {
            root = directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            do { try ditto(["-x", "-k", url.path, directory.path]) } catch { throw Failure.notASession }
        }
        let inside = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in [root] + inside {
            let transcript = folder.appendingPathComponent(transcriptName).path
            // Not a link: that would read some other file of this Mac's into
            // the session.
            guard isPlainFile(transcript), isPlainFile(folder.appendingPathComponent(infoName).path),
                  let info = FileManager.default.contents(atPath: folder.appendingPathComponent(infoName).path)
            else { continue }
            return Package(transcript: transcript, info: Info(text: String(decoding: info, as: UTF8.self)),
                           sidecar: folder.appendingPathComponent(sidecarName).path)
        }
        throw Failure.notASession
    }

    /// Adds the session to the project in `directory` as a new one, and says
    /// whether it is there.
    public static func add(_ package: Package, as id: String, in directory: String,
                           entrypoint: String?, executable: String) -> Bool {
        guard let transcript = SessionFork.run(source: package.transcript, forkID: id, name: package.info.name,
                                               entrypoint: entrypoint, directory: directory,
                                               executable: executable) else { return false }
        copySidecar(from: package.sidecar, to: (transcript as NSString).deletingPathExtension)
        return true
    }

    // MARK: - Files

    private static func isPlainFile(_ path: String) -> Bool {
        let type = try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
        return type == .typeRegular
    }

    /// Copies the files in the folders above, one by one, leaving links out.
    /// Best effort: the conversation stands without them.
    private static func copySidecar(from source: String, to destination: String) {
        let fm = FileManager.default
        for name in sidecarFolders {
            let from = source + "/" + name
            guard (try? fm.attributesOfItem(atPath: from)[.type] as? FileAttributeType) == .typeDirectory,
                  let files = fm.enumerator(atPath: from) else { continue }
            for case let file as String in files where isPlainFile(from + "/" + file) {
                let to = destination + "/" + name + "/" + file
                try? fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent,
                                        withIntermediateDirectories: true)
                try? fm.copyItem(atPath: from + "/" + file, toPath: to)
            }
        }
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.tool("ditto") }
    }

    // MARK: - Without vibeScroll

    static let importScript = #"""
    #!/bin/sh
    # Adds a shared Claude Code session to this Mac, as a new session of its own.
    #
    #   cd /path/to/your/project
    #   sh /path/to/this/folder/import.sh
    #
    # Needs Claude Code, signed in. Nothing is sent and no quota is used.
    set -u

    here=$(cd "$(dirname "$0")" && pwd -P)
    project=$(cd "${1:-.}" 2>/dev/null && pwd -P) || { echo "No such folder: $1" >&2; exit 1; }
    session="$here/session.jsonl"

    fail() { echo "$1" >&2; exit 1; }
    info() { sed -n "s/^$1=//p" "$here/info.txt" 2>/dev/null | head -1; }

    [ -f "$session" ] || fail "session.jsonl is missing next to import.sh. Unzip the whole folder first."
    case "$project" in
        "$here"|"$HOME"|/) fail "Run this from your project folder: cd /path/to/project && sh \"$here/import.sh\"" ;;
    esac

    # Claude Code: on the PATH, in its usual places, or inside an editor extension.
    claude=$(command -v claude 2>/dev/null) || claude=""
    if [ -z "$claude" ]; then
        for c in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
            [ -x "$c" ] && { claude=$c; break; }
        done
    fi
    if [ -z "$claude" ]; then
        claude=$(ls -t "$HOME"/.vscode/extensions/anthropic.claude-code-*/resources/native-binary/claude \
                       "$HOME"/.cursor/extensions/anthropic.claude-code-*/resources/native-binary/claude 2>/dev/null | head -1)
    fi
    [ -n "$claude" ] || fail "Claude Code was not found. Install it, sign in, and run this again."

    # The conversation does not bring the code with it.
    clean() { sed -e 's/\.git$//' -e 's#^[a-z]*://##' -e 's/^[^@/]*@//' -e 's#:#/#'; }
    remote=$(info remote); commit=$(info commit)
    mine=$(git -C "$project" remote get-url origin 2>/dev/null)
    if [ -n "$remote" ] && [ "$(printf '%s\n' "$remote" | clean)" != "$(printf '%s\n' "$mine" | clean)" ]; then
        echo "Note: this session belongs to $remote, which is not this folder's repository."
    elif [ -n "$commit" ] && [ "$(git -C "$project" rev-parse HEAD 2>/dev/null)" != "$commit" ]; then
        echo "Note: the session was shared at commit $(printf %.8s "$commit"); this folder is at a different one."
    fi

    name=$(info name); [ -n "$name" ] || name="Shared session"
    id=$(uuidgen | tr 'A-Z' 'a-z')
    # The entry point makes the session show up in VS Code's history too.
    output=$(cd "$project" && CLAUDE_CODE_ENTRYPOINT=claude-vscode "$claude" -p "/rename $name" \
        --resume "$session" --fork-session --session-id "$id" \
        --settings '{"disableAllHooks":true}' --strict-mcp-config </dev/null 2>&1)

    file=$(ls "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/projects/*/"$id.jsonl" 2>/dev/null | head -1)
    if [ -z "$file" ]; then
        echo "$output" >&2
        fail "Claude Code could not import the session. Update Claude Code and check that you are signed in."
    fi
    # Long command outputs and subagent logs live beside the conversation.
    [ -d "$here/session" ] && mkdir -p "${file%.jsonl}" && cp -R "$here/session/." "${file%.jsonl}/"

    echo
    echo "Imported: $name"
    echo "Continue in a terminal:"
    echo "  cd \"$project\" && \"$claude\" --resume $id"
    echo "Or in VS Code, with the project open:"
    echo "  open \"vscode://anthropic.claude-code/open?session=$id\""

    """#
}
