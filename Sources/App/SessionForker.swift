import AppKit
import Foundation
import VibeScrollCore

/// The fork button: copies a Claude Code session and opens the copy.
///
/// The copy appears in the list on its own once it is open, through the same
/// hooks as any other session.
@MainActor
final class SessionForker: ObservableObject {
    static let shared = SessionForker()

    /// Sessions being copied right now, so a second click does not make two.
    @Published private(set) var inFlight: Set<String> = []

    /// Claude Code only, and only where its transcript can be found.
    static func canFork(_ session: AgentSession) -> Bool {
        session.agentKind == .claude && transcriptPath(of: session) != nil && directory(of: session) != nil
    }

    static func transcriptPath(of session: AgentSession) -> String? {
        session.transcriptPath
            ?? directory(of: session).map { TranscriptReader.inferredPath(sessionId: session.id, cwd: $0) }
    }

    /// Where Claude Code has to run to find the session: the folder it was
    /// started in, not wherever it has since `cd`ed to.
    static func directory(of session: AgentSession) -> String? {
        session.workspace ?? session.project
    }

    func fork(_ session: AgentSession) {
        guard !inFlight.contains(session.id),
              let transcript = Self.transcriptPath(of: session),
              let directory = Self.directory(of: session) else { return }
        guard let executable = TaskRunner.discoverExecutable() else {
            Self.report(String(localized: "Claude Code executable not found. Set its path in Settings \u{203A} Tasks."))
            return
        }
        inFlight.insert(session.id)
        let forkID = UUID().uuidString.lowercased()
        let original = session.title ?? session.displayName ?? "Claude"

        Task {
            let name = await Task.detached(priority: .userInitiated) { () -> String? in
                let name = SessionFork.name(for: original, taken: Set(ForkLog.load().map(\.name)))
                guard SessionFork.run(source: session.id, forkID: forkID, name: name,
                                      entrypoint: SessionFork.entrypoint(at: transcript),
                                      directory: directory, executable: executable) != nil else { return nil }
                try? ForkLog.append(ForkRecord(id: forkID, parentID: session.id, name: name,
                                               directory: directory, createdAt: Date()))
                return name
            }.value
            inFlight.remove(session.id)
            guard name != nil else {
                Self.report(String(localized: "Claude Code could not copy this session."))
                return
            }
            SessionFocus.open(id: forkID, like: session, directory: directory, executable: executable)
        }
    }

    static func report(_ message: String) {
        NotificationManager.shared.notify(title: String(localized: "Could not fork the session"), body: message)
    }
}

/// Renaming a session where it lives, so the new name is what its own app
/// shows too.
@MainActor
enum SessionRenamer {
    static func canRename(_ session: AgentSession) -> Bool {
        session.agentKind == .claude || session.agentKind == .antigravity
    }

    /// Whether the name was taken.
    static func rename(_ session: AgentSession, to name: String) async -> Bool {
        switch session.agentKind {
        case .claude:
            guard let path = SessionForker.transcriptPath(of: session) else { return false }
            let id = session.id
            return await Task.detached(priority: .userInitiated) {
                (try? SessionTitle.rename(at: path, sessionID: id, to: name)) != nil
            }.value
        case .antigravity:
            return await AntigravityUsageProbe.rename(conversationID: session.id, to: name)
        default:
            return false
        }
    }
}
