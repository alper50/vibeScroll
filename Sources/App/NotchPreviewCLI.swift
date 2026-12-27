import AppKit
import SwiftUI
import VibeScrollCore

/// `vibescroll notch <dir>` — draws the notch island in each of its states and
/// writes them out as PNGs.
///
/// `vibescroll notch --hold [closed|sessions|card|tasks]` instead puts it in one
/// state with sample data and leaves it there, writing nothing, so its cost
/// can be read off `top` without the snapshots in the way.
///
/// A development affordance: whether the island sits
/// flush with the camera and reads at a glance cannot be judged from a test.
/// It uses the real window on the real notch, fed sample sessions and a sample
/// card, so what lands in the files is what the app draws.
@MainActor
enum NotchPreviewCLI {
    static func run(arguments: [String]) -> Never {
        let hold = arguments.first == "--hold" ? (arguments.dropFirst().first ?? "closed") : nil
        let dir = URL(fileURLWithPath: arguments.first ?? FileManager.default.currentDirectoryPath)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = NotchPreviewDelegate(directory: dir, hold: hold)
        app.delegate = delegate
        app.run()
        exit(0)
    }
}

@MainActor
private final class NotchPreviewDelegate: NSObject, NSApplicationDelegate {
    let directory: URL
    let hold: String?
    init(directory: URL, hold: String?) { self.directory = directory; self.hold = hold }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await walk() }
    }

    private func walk() async {
        let store = NotchDisplay.shared
        store.start()
        guard store.notchAvailable else {
            FileHandle.standardError.write(Data("No notched display connected.\n".utf8))
            exit(1)
        }
        let notch = NotchWindowController.shared
        let now = Date()

        if let hold {
            await self.hold(hold, notch: notch, now: now)
            return
        }

        // Nothing running: the right wing is folded away.
        CardController.shared.notchAvailabilityChanged()
        await pause(1.2)
        save("0-idle")

        let sessions = [
            AgentSession(id: "a", agentKind: .claude, project: "/Users/me/code/web-app",
                         title: "Fix the login redirect", state: .working, source: .hook, updatedAt: now,
                         stateSince: now.addingTimeInterval(-340), tokens: 182_000),
            AgentSession(id: "a2", agentKind: .claude, project: "/Users/me/code/web-app",
                         title: "Fix the login redirect (fork)", state: .waiting, source: .hook,
                         updatedAt: now, stateSince: now.addingTimeInterval(-80)),
            AgentSession(id: "b", agentKind: .codex, project: "/Users/me/code/api-gateway",
                         state: .waiting, source: .hook, updatedAt: now,
                         stateSince: now.addingTimeInterval(-45)),
        ]
        CardController.shared.consider(sessions: sessions, now: now)
        await pause(1.0)
        save("1-collapsed")
        // No quota reading yet: a waiting card's dot rides on the agent icon.
        notch.model.inbox.arrived(cardID: "early-card", alreadyVisible: false)
        await pause(0.6)
        save("1b-agent-dot")
        notch.model.inbox.viewed()

        UsageProbe.shared.showSample(QuotaSnapshot(
            provider: "claude", displayName: "Claude",
            windows: [QuotaWindow(kind: "session", percentUsed: 62, severity: .normal,
                                  resetsAt: now.addingTimeInterval(7200), isActive: true)],
            checkedAt: now))
        await pause(0.8)
        save("2-with-quota")

        // Quota but nobody working: the case where the ring once slid behind
        // the camera. Opened, since that is where it showed.
        let idle = sessions.map {
            AgentSession(id: $0.id, agentKind: $0.agentKind, project: $0.project,
                         state: .idle, source: .hook, updatedAt: now)
        }
        CardController.shared.consider(sessions: idle, now: now)
        CardController.shared.showPast([
            AgentSession(id: "p1", agentKind: .claude, project: "/Users/me/code/web-app",
                         title: "Tidy the settings page", state: .idle, source: .hook,
                         updatedAt: now.addingTimeInterval(-5400), hostBundleID: "com.microsoft.VSCode"),
            AgentSession(id: "p2", agentKind: .antigravity, project: "/Users/me/code/docs-site",
                         title: "Landing page copy", state: .idle, source: .hook,
                         updatedAt: now.addingTimeInterval(-15000), hostBundleID: "com.google.antigravity"),
        ])
        notch.expand(page: .sessions)
        await pause(1.0)
        save("2b2-past-sessions")
        notch.model.dropTargeted = true
        await pause(0.5)
        save("2b2b-drop")
        notch.model.dropTargeted = false
        CardController.shared.consider(sessions: [], now: now)
        await pause(1.0)
        save("2b3-only-past")
        CardController.shared.showPast(Array(CardController.shared.pastSessions.prefix(1)))
        await pause(1.0)
        save("2b4-one-row")
        CardController.shared.showPast([])
        await pause(1.0)
        save("2b5-empty")
        notch.model.dropTargeted = true
        await pause(0.5)
        save("2b6-empty-drop")
        notch.model.dropTargeted = false
        CardController.shared.consider(sessions: idle, now: now)
        CardController.shared.showPast([])
        await pause(1.0)
        save("2b-quota-no-agents-open")
        notch.collapse()
        await pause(0.8)

        // Idle: no quota beside the camera, and a card still waiting does
        // not bring it back. Bare notch both times.
        notch.model.inbox.arrived(cardID: "idle-card", alreadyVisible: false)
        await pause(0.8)
        save("2c-idle-unread")
        notch.model.inbox.viewed()
        await pause(0.8)
        save("2d-idle")

        CardController.shared.consider(sessions: sessions, now: now)
        await pause(0.8)

        let card = InfoCard(
            // A real card from the catalogue: this frame is a README screenshot.
            id: "bb-jesse-was-written-to-die", category: .breakingBad,
            title: "Jesse was written to die in season one",
            body: "The plan was to kill him off early. Aaron Paul's performance changed it, and the show became a two-hander instead of one man's story.")
        CardController.shared.preview(card)
        notch.collapse()
        await pause(0.8)
        notch.model.inbox.arrived(cardID: card.id, alreadyVisible: false)
        await pause(0.6)
        save("3-collapsed-badge")

        // The opening, frame by frame.
        notch.expand()
        for step in 1...5 {
            await pause(0.09)
            save("4-opening-\(step)")
        }
        await pause(4.0)   // lets the typewriter finish
        save("5-open-card")

        notch.select(.sessions)
        await pause(0.12)
        save("6-sliding")
        await pause(0.8)
        save("7-open-sessions")

        notch.select(.tasks)
        await pause(0.8)
        save("8-open-tasks")

        // A session whose own turn is over, waiting on three background
        // subagents, beside one with a subagent still in its turn.
        var waiting = sessions[0]
        waiting.subagents = ["a1": now, "a2": now, "a3": now]
        waiting.mainStoppedAt = now
        var helper = sessions[2]
        helper.subagents = ["b1": now]
        CardController.shared.consider(sessions: [waiting, helper], now: now)
        notch.select(.sessions)
        await pause(0.8)
        save("9-open-subagents")
        notch.collapse()
        await pause(1.0)
        save("9b-collapsed-subagents")

        // A chip per agent: one Claude beside one Antigravity reads as one of
        // each, not "2" under whichever spoke last.
        // Named like real projects: these frames are the README's screenshots.
        let projects: [String: (name: String, title: String?, minutes: Double)] = [
            "c1": ("checkout-api", "Refund flow", 12), "c2": ("checkout-api", "Refund flow (fork)", 3),
            "g1": ("mobile-app", "Onboarding", 7), "x1": ("data-pipeline", nil, 21),
            "d1": ("docs-site", nil, 2), "d2": ("infra", nil, 5)]
        func live(_ id: String, _ kind: AgentKind, _ state: AgentState = .working) -> AgentSession {
            AgentSession(id: id, agentKind: kind,
                         project: "/Users/me/code/\(projects[id]?.name ?? id)",
                         title: projects[id]?.title,
                         state: state, source: .hook, updatedAt: now,
                         stateSince: now.addingTimeInterval(-60 * (projects[id]?.minutes ?? 1)))
        }
        CardController.shared.consider(sessions: [live("c1", .claude), live("g1", .antigravity)], now: now)
        await pause(1.0)
        save("10-two-agents")
        notch.expand(page: .sessions)
        await pause(1.0)
        save("10b-two-agents-open")
        notch.collapse()
        await pause(0.8)

        // One of them waiting on you, one with two sessions, and subagents.
        var busy = live("c2", .claude)
        busy.subagents = ["s1": now, "s2": now]
        CardController.shared.consider(sessions: [
            live("c1", .claude), busy, live("g1", .antigravity, .waiting), live("x1", .gemini),
        ], now: now)
        await pause(1.0)
        save("11-three-agents-waiting")

        // More agents than chips: the rest fold into "+N".
        CardController.shared.consider(sessions: [
            live("c1", .claude), busy, live("g1", .antigravity), live("x1", .gemini),
            live("d1", .codex), live("d2", .codex),
        ], now: now)
        await pause(1.0)
        save("12-overflow")

        // Two IDEs, each with subagents of its own: each count sits on the
        // chip of the agent it belongs to.
        var claudeWithHelpers = live("c1", .claude)
        claudeWithHelpers.subagents = ["h1": now, "h2": now]
        var antigravityWithHelper = live("g1", .antigravity)
        antigravityWithHelper.subagents = ["h3": now]
        CardController.shared.consider(sessions: [claudeWithHelpers, antigravityWithHelper], now: now)
        await pause(1.0)
        save("14-subagents-per-agent")

        // Antigravity's quota beside Claude's: a chip each, its icon in the
        // ring. Its tightest pool on the chip.
        AntigravityUsageProbe.shared.showSample(QuotaSnapshot(
            provider: "antigravity", displayName: "Antigravity",
            windows: [QuotaWindow(kind: "gemini", percentUsed: 23, severity: .unknown,
                                  resetsAt: now.addingTimeInterval(9000), isActive: true),
                      QuotaWindow(kind: "claude", percentUsed: 0, severity: .unknown,
                                  resetsAt: now.addingTimeInterval(18000), isActive: true)],
            checkedAt: now))
        CardController.shared.consider(sessions: [live("c1", .claude), live("g1", .antigravity)], now: now)
        await pause(1.0)
        save("15-two-quotas")
        notch.model.inbox.arrived(cardID: "quota-card", alreadyVisible: false)
        await pause(0.6)
        save("15b-two-quotas-dot")
        notch.model.inbox.viewed()
        notch.expand(page: .sessions)
        await pause(1.0)
        save("15c-two-quotas-open")
        // A fork beside its original: the README's first image.
        CardController.shared.consider(sessions: [live("c1", .claude), live("c2", .claude, .waiting),
                                                  live("g1", .antigravity)], now: now)
        await pause(1.0)
        save("15e-fork")
        notch.collapse()
        await pause(0.8)
        // Antigravity still open, but only Claude working: its quota stays out.
        CardController.shared.consider(sessions: [live("c1", .claude)], now: now)
        await pause(1.0)
        save("15d-antigravity-idle")
        AntigravityUsageProbe.shared.showSample(nil)

        // Back to one agent: the wing shrinks to its usual width.
        CardController.shared.consider(sessions: [live("c1", .claude)], now: now)
        await pause(1.0)
        save("13-one-agent")

        exit(0)
    }


    /// One state, sample data, no snapshots, until killed.
    private func hold(_ state: String, notch: NotchWindowController, now: Date) async {
        CardController.shared.consider(sessions: [
            AgentSession(id: "a", agentKind: .claude, project: "/Users/me/code/web-app",
                         title: "Fix the login redirect", state: .working, source: .hook, updatedAt: now,
                         stateSince: now.addingTimeInterval(-340), tokens: 182_000),
        ], now: now)
        UsageProbe.shared.showSample(QuotaSnapshot(
            provider: "claude", displayName: "Claude",
            windows: [QuotaWindow(kind: "session", percentUsed: 62, severity: .normal,
                                  resetsAt: nil, isActive: true)],
            checkedAt: now))
        switch state {
        case "sessions": notch.expand(page: .sessions)
        case "tasks": notch.expand(page: .tasks)
        case "card":
            CardController.shared.preview(InfoCard(
                id: "hold", category: .breakingBad, title: "A sample card",
                body: "Held open so its cost can be measured."))
        default: break
        }
        print("holding \(state) — pid \(ProcessInfo.processInfo.processIdentifier)")
    }

    private func save(_ name: String) {
        guard let rep = NotchWindowController.shared.snapshot(),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? png.write(to: directory.appendingPathComponent("\(name).png"))
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
