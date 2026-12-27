import AppKit
import Foundation
import UniformTypeIdentifiers
import VibeScrollCore

/// The share button, and taking in what somebody else shared.
@MainActor
final class SessionSharer: NSObject, ObservableObject {
    static let shared = SessionSharer()

    /// Sessions being packed right now.
    @Published private(set) var inFlight: Set<String> = []
    /// A shared session is being taken in.
    @Published private(set) var importing = false

    /// Zips wait here for AirDrop or Messages to pick them up, so they cannot
    /// go the moment the share menu closes. Cleared of old ones on each share.
    private nonisolated static let outbox = FileManager.default.temporaryDirectory
        .appendingPathComponent("vibescroll-shared", isDirectory: true)
    private nonisolated static let keepFor: TimeInterval = 86_400

    // MARK: - Out

    /// Forks the session, packs the fork, and offers the zip. The session
    /// itself can be mid-answer; it is not touched.
    func share(_ session: AgentSession) {
        guard !inFlight.contains(session.id),
              let transcript = SessionForker.transcriptPath(of: session),
              let directory = SessionForker.directory(of: session) else { return }
        guard let executable = TaskRunner.discoverExecutable() else { return Self.reportMissingClaude() }
        inFlight.insert(session.id)
        let name = SessionTitle.clean(session.title ?? session.displayName ?? "") ?? "Claude"

        Task {
            let zip = await Task.detached(priority: .userInitiated) { () -> URL? in
                Self.clearOutbox()
                let forkID = UUID().uuidString.lowercased()
                guard let fork = SessionFork.run(source: session.id, forkID: forkID, name: name,
                                                 entrypoint: SessionFork.entrypoint(at: transcript),
                                                 directory: directory, executable: executable) else { return nil }
                // The fork was only made to be packed.
                defer {
                    try? FileManager.default.removeItem(atPath: fork)
                    try? FileManager.default.removeItem(atPath: (fork as NSString).deletingPathExtension)
                }
                let info = Self.info(name: name, directory: directory)
                return try? SessionShare.pack(
                    transcript: fork, original: transcript, info: info, readme: Self.readme(for: name),
                    in: Self.outbox.appendingPathComponent(forkID, isDirectory: true))
            }.value
            inFlight.remove(session.id)
            guard let zip else {
                Self.alert(String(localized: "Could not share the session"),
                           String(localized: "Claude Code could not copy this session."))
                return
            }
            NotchWindowController.shared.offer(zip, delegate: self)
        }
    }

    private nonisolated static func info(name: String, directory: String) -> SessionShare.Info {
        func git(_ arguments: String...) -> String? {
            let output = Git.run(arguments, in: directory)
            return output.succeeded ? output.text : nil
        }
        return SessionShare.Info(name: name,
                                 remote: git("remote", "get-url", "origin").map(SessionShare.withoutCredentials),
                                 subfolder: git("rev-parse", "--show-prefix") ?? "",
                                 commit: git("rev-parse", "--verify", "HEAD"))
    }

    private nonisolated static func readme(for name: String) -> String {
        let command = "sh ~/Downloads/\(SessionShare.folderName(for: name))/import.sh"
        return String(localized: """
            This is a Claude Code session: \(name)

            With vibeScroll: drop the zip, or this folder, on the notch.

            Without it: open Terminal in your copy of the project and run

                \(command)

            Claude Code has to be installed and signed in. The session is added as a new one of your own. It brings the conversation, not the code.
            """) + "\n"
    }

    private nonisolated static func clearOutbox() {
        let fm = FileManager.default
        let old = (try? fm.contentsOfDirectory(at: outbox, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in old {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, Date().timeIntervalSince(date) > keepFor { try? fm.removeItem(at: url) }
        }
    }

    // MARK: - In

    /// Whether something dragged over the notch could be a shared session.
    nonisolated static func mayBeSession(_ url: URL) -> Bool {
        url.isFileURL && (url.pathExtension.lowercased() == "zip" || url.hasDirectoryPath)
    }

    func chooseAndImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip, .folder]
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose the session you were sent.")
        panel.prompt = String(localized: "Import")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importSession(from: url)
    }

    func importSession(from url: URL) {
        guard !importing else { return }
        guard let executable = TaskRunner.discoverExecutable() else { return Self.reportMissingClaude() }
        importing = true
        Task {
            await take(url, executable: executable)
            importing = false
        }
    }

    private func take(_ url: URL, executable: String) async {
        let unpacked = FileManager.default.temporaryDirectory
            .appendingPathComponent("vibescroll-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: unpacked) }

        let opened = await Task.detached(priority: .userInitiated) { () -> (SessionShare.Package, [String])? in
            guard let package = try? SessionShare.open(url, unpackingInto: unpacked) else { return nil }
            return (package, Self.projects(for: package.info))
        }.value
        guard let (package, projects) = opened else {
            Self.alert(String(localized: "Could not import the session"),
                       String(localized: "\u{201C}\(url.lastPathComponent)\u{201D} is not a session shared from vibeScroll."))
            return
        }
        // One copy of the project on this Mac: that is the one meant.
        guard let directory = projects.count == 1 ? projects[0]
            : Self.chooseProject(for: package.info, startingAt: projects.first) else { return }

        let id = UUID().uuidString.lowercased()
        let editor = SessionFocus.editorWithClaude()
        let added = await Task.detached(priority: .userInitiated) {
            SessionShare.add(package, as: id, in: directory,
                             entrypoint: editor == nil ? "cli" : "claude-vscode", executable: executable)
        }.value
        guard added else {
            Self.alert(String(localized: "Could not import the session"),
                       String(localized: "Claude Code would not open it. Update Claude Code and check that you are signed in."))
            return
        }
        let session = AgentSession(id: id, agentKind: .claude, project: directory, workspace: directory,
                                   title: package.info.name, state: .idle, source: .hook, updatedAt: Date(),
                                   hostBundleID: editor)
        NotchWindowController.shared.collapse()
        SessionFocus.open(id: id, like: session, directory: directory, executable: executable)

        let commit = package.info.commit
        let differs = await Task.detached(priority: .utility) {
            commit != nil && Git.run(["rev-parse", "--verify", "HEAD"], in: directory).text != commit
        }.value
        if differs {
            NotificationManager.shared.notify(
                title: String(localized: "Session imported: \(package.info.name)"),
                body: String(localized: "Your copy of the project is at a different commit than the one it was shared from."))
        }
    }

    /// Folders on this Mac that are the project the session came from.
    private nonisolated static func projects(for info: SessionShare.Info) -> [String] {
        guard let remote = info.remote else { return [] }
        var isFolder: ObjCBool = false
        var found: [String] = []
        // Not the task runner's own checkouts.
        for folder in SessionShare.knownProjects() where !folder.hasPrefix(VibeScrollPaths.baseDir)
            && FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder) && isFolder.boolValue {
            let origin = Git.run(["remote", "get-url", "origin"], in: folder)
            guard origin.succeeded, SessionShare.sameRepository(origin.text, remote),
                  Git.run(["rev-parse", "--show-prefix"], in: folder).text == info.subfolder else { continue }
            found.append(folder)
        }
        return found
    }

    private static func chooseProject(for info: SessionShare.Info, startingAt folder: String?) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose the project folder \u{201C}\(info.name)\u{201D} carries on in.")
        panel.prompt = String(localized: "Import Here")
        if let folder { panel.directoryURL = URL(fileURLWithPath: folder) }
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    // MARK: - Messages

    private static func reportMissingClaude() {
        alert(String(localized: "Claude Code not found"),
              String(localized: "Claude Code executable not found. Set its path in Settings \u{203A} Tasks."))
    }

    /// An alert, not a notification: this answers something just clicked, and
    /// notifications may be off.
    private static func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

// MARK: - Share menu

extension SessionSharer: NSSharingServicePickerDelegate {
    /// Adds Finder: not every app a file can be sent with is in the menu.
    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any],
                                          proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
        let urls = items.compactMap { $0 as? URL }
        let image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil) ?? NSImage()
        let finder = NSSharingService(title: String(localized: "Show in Finder"), image: image, alternateImage: nil) {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
        return [finder] + proposed
    }

    /// The service's own window belongs to this app, which has none in front.
    nonisolated func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard service != nil else { return }
        MainActor.assumeIsolated { NSApp.activate(ignoringOtherApps: true) }
    }
}
