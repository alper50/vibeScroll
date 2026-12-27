import AppKit
import Foundation
import VibeScrollCore

/// Brings the window running a given agent session to the front.
///
/// How precisely we can land depends entirely on what the host exposes, and the
/// honest answer differs per app:
///
/// - **Terminal.app / iTerm2** — both publish a per-tab `tty` over AppleScript,
///   so we focus the *exact* window and tab.
/// - **Warp** — no tab scripting, but it sets `WARP_FOCUS_URL`, a deep link to
///   the exact pane.
/// - **VS Code, Cursor, Windsurf** — no scripting dictionary and no API for
///   selecting a terminal tab, so tab-level focus is impossible. Their URL
///   scheme does focus the window already holding a folder, so opening the
///   session's *workspace* lands on the right window. This is the path that
///   matters for an agent running as an IDE extension, where there is no
///   `TERM_PROGRAM` and no tty at all. See `EditorLink` for why the link asks
///   for a new window: without that, a folder nobody has open was loaded into
///   the last active window, reloading it and closing the session inside.
///   A Claude Code session in the extension's own tab goes one step further:
///   the extension answers a link that names the session.
/// - **Anything else** — activate the app and stop there.
enum SessionFocus {

    /// osascript can block for a beat while the target app comes forward; keep
    /// it off the main thread so the card stays responsive.
    private static let queue = DispatchQueue(label: "vibescroll.session-focus", qos: .userInitiated)

    /// Bundle id per `TERM_PROGRAM`, for terminals we can't script.
    private static let bundleIDsByTermProgram: [String: String] = [
        "Apple_Terminal": "com.apple.Terminal",
        "iTerm.app": "com.googlecode.iterm2",
        "WarpTerminal": "dev.warp.Warp-Stable",
        "vscode": "com.microsoft.VSCode",
        "ghostty": "com.mitchellh.ghostty",
        "Hyper": "co.zeit.hyper",
        "Tabby": "org.tabby",
        "kitty": "net.kovidgoyal.kitty",
        "alacritty": "org.alacritty",
    ]

    /// True when clicking this session can do anything at all. The row is only
    /// made clickable when this is true, so a dead click is impossible.
    static func canFocus(_ session: AgentSession) -> Bool {
        target(for: session) != nil
    }

    @MainActor
    static func focus(_ session: AgentSession) {
        // Closed: there is no window to find, so it is picked up again.
        if session.hasEnded == true, SessionForker.canFork(session),
           let directory = SessionForker.directory(of: session),
           let executable = TaskRunner.discoverExecutable() {
            open(id: session.id, like: session, directory: directory, executable: executable)
            return
        }
        guard let target = target(for: session) else { return }
        queue.async {
            switch target {
            case .appleTerminalTab(let tty):
                runScript(appleTerminalScript(tty: tty))
            case .iTermTab(let tty):
                runScript(iTermScript(tty: tty))
            case .url(let url):
                NSWorkspace.shared.open(url)
            case .editorSession(let window, let session, let folder):
                openEditorSession(window: window, session: session, folder: folder)
            case .activate(let bundleID):
                activate(bundleID: bundleID)
            }
        }
    }

    // MARK: - Routing

    private enum Target {
        case appleTerminalTab(tty: String)
        case iTermTab(tty: String)
        case url(URL)
        case editorSession(window: URL, session: URL, folder: String)
        case activate(bundleID: String)
    }

    /// Resolution order runs most precise first: exact tab, then exact pane,
    /// then the right editor window, then merely the right app.
    private static func target(for session: AgentSession) -> Target? {
        if let tty = session.terminalTTY {
            switch session.terminalProgram {
            case "Apple_Terminal": return .appleTerminalTab(tty: tty)
            case "iTerm.app":      return .iTermTab(tty: tty)
            default:               break
            }
        }
        if let raw = session.terminalFocusURL, let url = URL(string: raw), url.scheme != nil {
            return .url(url)
        }
        let bundleID = session.hostBundleID
            ?? session.terminalProgram.flatMap { bundleIDsByTermProgram[$0] }
        guard let bundleID else { return nil }

        // The workspace, not the current `cwd`: after a `cd` into a subfolder
        // the cwd names a folder no window has open.
        if let url = EditorLink.url(bundleID: bundleID,
                                    projectPath: session.workspace ?? session.project) {
            // Only for a session in the extension's own tab. One running in
            // the editor's terminal would be opened a second time by the link,
            // with two processes then writing one conversation.
            if session.agentKind == .claude, session.terminalTTY == nil,
               let folder = session.workspace ?? session.project,
               let link = EditorLink.claudeSessionURL(bundleID: bundleID, sessionID: session.id) {
                return .editorSession(window: url, session: link, folder: folder)
            }
            return .url(url)
        }
        return .activate(bundleID: bundleID)
    }

    /// The project's window first, then the session in it: the editor hands
    /// the second link to whichever window was used last.
    ///
    /// A window that was not open yet has to load, and may first ask whether
    /// the folder is trusted. The link waits until Claude Code is running in
    /// it; sent earlier it is lost. Runs on `queue`.
    private static func openEditorSession(window: URL, session: URL, folder: String) {
        opening += 1
        NSWorkspace.shared.open(window)
        if EditorWindows.hasClaude(in: folder) {
            queue.asyncAfter(deadline: .now() + windowSettle) { NSWorkspace.shared.open(session) }
        } else {
            wait(for: folder, until: Date() + windowPatience, turn: opening) {
                // Forward again: another window may have been used meanwhile.
                NSWorkspace.shared.open(window)
                queue.asyncAfter(deadline: .now() + windowSettle) { NSWorkspace.shared.open(session) }
            }
        }
    }

    private static func wait(for folder: String, until deadline: Date, turn: Int,
                             then ready: @escaping @Sendable () -> Void) {
        queue.asyncAfter(deadline: .now() + 0.5) {
            // Something else was opened since: that is where the user is now.
            guard turn == opening, Date() < deadline else { return }
            if EditorWindows.hasClaude(in: folder) { ready() } else {
                wait(for: folder, until: deadline, turn: turn, then: ready)
            }
        }
    }

    /// Counts what has been opened, so a newer click ends an older wait.
    /// Touched on `queue` only.
    nonisolated(unsafe) private static var opening = 0
    /// How long the project's window gets to come forward.
    private static let windowSettle: TimeInterval = 0.8
    /// How long a new window gets to load, its trust question included.
    private static let windowPatience: TimeInterval = 90

    // MARK: - Forks and closed sessions

    /// Opens a session nothing is running — a fresh fork, or one that was
    /// closed — where `original` lived: in the editor if that is
    /// where the original is and it has the extension, otherwise in a new
    /// terminal tab.
    static func open(id: String, like original: AgentSession, directory: String, executable: String) {
        let bundleID = original.hostBundleID
            ?? original.terminalProgram.flatMap { bundleIDsByTermProgram[$0] }
        if original.terminalTTY == nil || editorHasClaude(bundleID),
           let window = EditorLink.url(bundleID: bundleID, projectPath: directory),
           let link = EditorLink.claudeSessionURL(bundleID: bundleID, sessionID: id) {
            queue.async { openEditorSession(window: window, session: link, folder: directory) }
            return
        }
        let command = SessionFork.resumeCommand(executable: executable, sessionID: id, directory: directory)
        let inITerm = original.terminalProgram == "iTerm.app"
        queue.async { runScript(inITerm ? iTermRunScript(command) : terminalRunScript(command)) }
    }

    /// The editor a session from somebody else opens in: the first installed
    /// one with Claude Code in it. `nil` means a terminal.
    static func editorWithClaude() -> String? {
        ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
         "com.microsoft.VSCodeInsiders", "com.exafunction.windsurf"].first {
            editorHasClaude($0) && NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
    }

    private static func editorHasClaude(_ bundleID: String?) -> Bool {
        let folders = ["com.microsoft.VSCode": ".vscode",
                       "com.microsoft.VSCodeInsiders": ".vscode-insiders",
                       "com.todesktop.230313mzl4w4u92": ".cursor",
                       "com.exafunction.windsurf": ".windsurf"]
        guard let folder = bundleID.flatMap({ folders[$0] }) else { return false }
        let entries = try? FileManager.default.contentsOfDirectory(
            atPath: NSHomeDirectory() + "/\(folder)/extensions")
        return entries?.contains { $0.hasPrefix("anthropic.claude-code-") } ?? false
    }

    private static func activate(bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    // MARK: - AppleScript

    private static func appleTerminalScript(tty: String) -> String {
        """
        tell application id "com.apple.Terminal"
            activate
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        if (tty of t) is "\(tty)" then
                            set selected of t to true
                            set frontmost of w to true
                            return
                        end if
                    end try
                end repeat
            end repeat
        end tell
        """
    }

    private static func iTermScript(tty: String) -> String {
        """
        tell application id "com.googlecode.iterm2"
            activate
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        try
                            if (tty of s) is "\(tty)" then
                                select w
                                select t
                                select s
                                return
                            end if
                        end try
                    end repeat
                end repeat
            end repeat
        end tell
        """
    }

    private static func appleScriptQuoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func terminalRunScript(_ command: String) -> String {
        """
        tell application id "com.apple.Terminal"
            activate
            do script \(appleScriptQuoted(command))
        end tell
        """
    }

    private static func iTermRunScript(_ command: String) -> String {
        """
        tell application id "com.googlecode.iterm2"
            activate
            if (count of windows) is 0 then
                set w to (create window with default profile)
            else
                set w to current window
                tell w to create tab with default profile
            end if
            tell current session of w to write text \(appleScriptQuoted(command))
        end tell
        """
    }

    private static func runScript(_ source: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        try? process.run()
    }
}
