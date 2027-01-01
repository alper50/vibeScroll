import AppKit
import VibeScrollCore

/// `vibescroll film <dir>` — plays a short scene on the real island with
/// sample sessions and writes every frame, for the README's animation.
/// `scripts/make-demo.sh` turns the frames into the GIF.
///
/// What it films is the app: the same window, views and springs, so the
/// animation cannot show something vibeScroll does not do.
@MainActor
enum NotchFilmCLI {
    static func run(arguments: [String]) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = NotchFilmDelegate(
            directory: URL(fileURLWithPath: arguments.first ?? FileManager.default.currentDirectoryPath))
        app.delegate = delegate
        app.run()
        exit(0)
    }
}

@MainActor
private final class NotchFilmDelegate: NSObject, NSApplicationDelegate {
    let directory: URL
    private var frames: [(time: Double, image: NSBitmapImageRep)] = []
    private var marks: [(time: Double, name: String)] = []
    private var start = Date()

    init(directory: URL) { self.directory = directory }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await play() }
    }

    private func play() async {
        NotchDisplay.shared.start()
        guard NotchDisplay.shared.notchAvailable else {
            FileHandle.standardError.write(Data("No notched display connected.\n".utf8))
            exit(1)
        }
        let notch = NotchWindowController.shared
        let cards = CardController.shared
        let now = Date()

        func session(_ id: String, _ kind: AgentKind, _ project: String, _ title: String,
                     _ state: AgentState = .working, minutes: Double) -> AgentSession {
            AgentSession(id: id, agentKind: kind, project: "/Users/me/code/\(project)", title: title,
                         state: state, source: .hook, updatedAt: now,
                         stateSince: Date().addingTimeInterval(-60 * minutes))
        }
        let claude = session("c1", .claude, "checkout", "Refund flow", minutes: 12)
        let antigravity = session("g1", .antigravity, "mobile-app", "Onboarding", minutes: 7)
        // Made when they appear, so their clocks start there.
        func waiting() -> AgentSession { session("g1", .antigravity, "mobile-app", "Onboarding", .waiting, minutes: 0) }
        func fork() -> AgentSession { session("c2", .claude, "checkout", "Refund flow (fork)", minutes: 0) }
        func imported() -> AgentSession { session("c3", .claude, "design-system", "Dark mode", minutes: 0) }

        func window(_ kind: String, _ percent: Int) -> QuotaWindow {
            QuotaWindow(kind: kind, percentUsed: percent, severity: .normal,
                        resetsAt: now.addingTimeInterval(7200), isActive: true)
        }
        UsageProbe.shared.showSample(QuotaSnapshot(
            provider: "claude", displayName: "Claude", windows: [window("session", 62)], checkedAt: now))
        AntigravityUsageProbe.shared.showSample(QuotaSnapshot(
            provider: "antigravity", displayName: "Antigravity", windows: [window("gemini", 23)], checkedAt: now))
        cards.notchAvailabilityChanged()
        cards.consider(sessions: [claude, antigravity], now: now)
        await pause(1.5)

        start = Date()
        mark("closed")
        await roll(1.8)
        let asking = waiting()
        cards.consider(sessions: [claude, asking], now: now)
        mark("waiting")
        await roll(2.2)
        notch.expand(page: .sessions)
        mark("open")
        await roll(2.6)
        let copy = fork()
        cards.consider(sessions: [claude, copy, asking], now: now)
        mark("fork")
        await roll(2.4)
        notch.model.dropTargeted = true
        mark("drag")
        await roll(1.3)
        notch.model.dropTargeted = false
        cards.consider(sessions: [claude, copy, imported(), asking], now: now)
        mark("drop")
        await roll(2.0)
        cards.preview(InfoCard(
            id: "bb-jesse-was-written-to-die", category: .breakingBad,
            title: "Jesse was written to die in season one",
            body: "The plan was to kill him off early. Aaron Paul's performance changed it, and the show became a two-hander instead of one man's story."))
        notch.select(.card)
        mark("card")
        await roll(4.6)
        cards.consider(sessions: [claude, antigravity], now: now)
        notch.collapse()
        mark("close")
        await roll(1.2)
        mark("end")
        write()
        exit(0)
    }

    private func mark(_ name: String) { marks.append((Date().timeIntervalSince(start), name)) }

    /// Films for a while, as fast as the window can be read, up to 25 a second.
    private func roll(_ seconds: Double) async {
        let end = Date() + seconds
        while Date() < end {
            let began = Date()
            if let image = NotchWindowController.shared.snapshot() {
                frames.append((began.timeIntervalSince(start), image))
            }
            await pause(max(0.002, 0.04 - Date().timeIntervalSince(began)))
        }
    }

    private func write() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var index = ""
        for (number, frame) in frames.enumerated() {
            let name = String(format: "f%04d.png", number)
            try? frame.image.representation(using: .png, properties: [:])?
                .write(to: directory.appendingPathComponent(name))
            index += "frame \(frame.time) \(name)\n"
        }
        for mark in marks { index += "mark \(mark.time) \(mark.name)\n" }
        try? Data(index.utf8).write(to: directory.appendingPathComponent("index.txt"))
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
