import Foundation
import VibeScrollCore

/// Owns the live session state inside the running app: starts the socket
/// server, drains any queued events on launch, applies incoming events and
/// prunes stale ones, and publishes a display-ordered list to the UI.
///
/// All `SessionStore` access is confined to the main actor. Transcript reads
/// happen off it — they are file IO plus JSON parsing, and running them inline
/// would stutter the UI during heavy agent activity.
@MainActor
final class AppDaemon: ObservableObject {
    static let shared = AppDaemon()

    @Published private(set) var sessions: [AgentSession] = []

    private let store = SessionStore()
    fileprivate let server = EventSocketServer(path: VibeScrollPaths.socketPath)
    private var pruneTimer: Timer?

    func start() {
        // A stray write to a peer that already went away must return EPIPE, not
        // SIGPIPE-kill the whole app.
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(
            atPath: VibeScrollPaths.baseDir, withIntermediateDirectories: true
        )

        loadPast()

        // Replay queued events with their original timestamps (not "now"), so
        // sessions that ended while the app was closed look stale and get
        // pruned immediately instead of resurrecting as "working".
        EventSocketServer.drainQueue(directory: VibeScrollPaths.queueDir) { [store] event in
            store.apply(event, now: event.timestamp)
        }
        store.prune(now: Date())
        refresh()
        refreshArchived()

        try? server.start { event in
            Task { @MainActor [weak self] in self?.ingest(event) }
        }

        pruneTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            Task { @MainActor [weak self] in self?.prune() }
        }
    }

    // MARK: - Past sessions

    private static let pastPath = VibeScrollPaths.baseDir + "/past-sessions.json"
    private var savedPast: [AgentSession] = []

    private func loadPast() {
        guard let data = FileManager.default.contents(atPath: Self.pastPath),
              let sessions = try? JSONDecoder().decode([AgentSession].self, from: data) else { return }
        // One whose transcript has been deleted cannot be gone back to.
        savedPast = sessions
        store.restorePast(sessions.filter {
            $0.transcriptPath.map(FileManager.default.fileExists(atPath:)) ?? true
        }, now: Date())
    }

    /// Hands the past list to the notch, and to disk when it has changed.
    private func publishPast() {
        // A queued task's run is the queue's to show, not the user's session.
        let past = store.past.filter { !TaskQueueStore.shared.ownsSession($0.id) }
        // Archived ones stay on record: un-archiving brings them back.
        CardController.shared.showPast(Array(
            past.filter { !ArchivedSessions.hides($0, archived: archived) }
                .prefix(SessionStore.maxPastShown)))
        guard past != savedPast else { return }
        savedPast = past
        guard let data = try? JSONEncoder().encode(past) else { return }
        try? data.write(to: URL(fileURLWithPath: Self.pastPath), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.pastPath)
    }

    /// Sessions archived in an editor's history, which the list leaves out.
    private var archived: Set<String> = []

    private func refreshArchived() {
        Task {
            let ids = await Task.detached(priority: .utility) { ArchivedSessions.ids() }.value
            guard ids != archived else { return }
            archived = ids
            refresh()
        }
    }

    /// The live sessions, as listed.
    private var listed: [AgentSession] {
        store.sorted.filter { !ArchivedSessions.hides($0, archived: archived) }
    }

    func clearSessions() {
        store.clear()
        refresh()
    }

    func removeSession(_ id: String) {
        store.remove(id: id)
        refresh()
    }

    /// The user typed a new name for a session. Shown at once, and put back
    /// if the session's own app would not take it.
    func rename(_ session: AgentSession, to typed: String) {
        guard let name = SessionTitle.clean(typed), name != session.title else { return }
        let previous = session.title
        store.updateTitle(id: session.id, title: name)
        refresh()
        Task {
            guard await !SessionRenamer.rename(session, to: name) else { return }
            if store.anySession(id: session.id)?.title == name {
                store.updateTitle(id: session.id, title: previous ?? "")
                refresh()
            }
            NotificationManager.shared.notify(
                title: String(localized: "Could not rename the session"),
                body: session.agentKind == .antigravity
                    ? String(localized: "Antigravity has to be open to rename a conversation.")
                    : String(localized: "Its transcript could not be written."))
        }
    }

    // MARK: - Ingest

    private func ingest(_ event: AgentEvent) {
        // You sent a prompt: the acknowledgement, straight away — before any
        // bookkeeping, since it answers you. Not for the task queue's own
        // runs, which nobody just typed.
        if PromptSubmit.matches(agent: event.agentKind, eventName: event.eventName),
           !TaskQueueStore.shared.ownsSession(event.sessionId) {
            SoundSettings.shared.play(.submitted)
        }
        let before = store.session(id: event.sessionId)?.state
        // A finished subagent's tokens belong to the session it worked for,
        // whatever the event does to that session's state.
        feedSubagentUsage(for: event)
        guard let updated = store.apply(event, now: Date()) else {
            refresh()
            return
        }
        // The last subagent is back while the session's own turn is over: if
        // nothing more is heard within the grace, that is the end of the work.
        // Checked at exactly that moment rather than on the next 10-second
        // prune, so the one "done" is not up to ten seconds late.
        if updated.subagentsFinishedAt != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + Subagents.finishGrace + 0.2) {
                MainActor.assumeIsolated { AppDaemon.shared.prune() }
            }
        }
        resolveTitle(for: event)
        resolveModel(for: event)
        feedUsage(for: event)
        // The turn ended on the account's limit. Said once, as the quota
        // alert it is — the "done" a plain state change would play is not
        // what happened.
        if TurnFailure.isRateLimit(event.failure), event.subagentId == nil {
            announceRateLimit(sessionId: event.sessionId)
        }
        // Its own turn is over but the session is waiting on subagents: the
        // transcript is not read for a question yet, but the turn's tokens
        // and any limit error in it still are — waiting must not hide them.
        if event.agentKind == .claude, event.eventName == "Stop", updated.isWaitingOnSubagents,
           let path = transcriptPath(for: event) {
            readClaudeUsage(at: path, creditingSession: event.sessionId)
        }

        // Claude's Stop hook fires identically whether the agent is truly done
        // or just ended its turn by asking the user a question — hold the
        // notification until an async transcript check resolves, so we fire
        // exactly one notification reflecting the true final state.
        if event.agentKind == .claude, event.eventName == "Stop", updated.state == .done {
            refineDoneIfQuestion(event: event, before: before, session: updated)
        } else {
            notifyIfNeeded(before: before, session: updated)
        }
        refresh()
    }

    /// The agent's transcript for this event: the path the hook reported, or the
    /// one Claude Code's layout implies. One helper because three separate
    /// features need the same fallback and must never disagree about it.
    private func transcriptPath(for event: AgentEvent) -> String? {
        event.transcriptPath
            ?? event.project.map { TranscriptReader.inferredPath(sessionId: event.sessionId, cwd: $0) }
    }

    // MARK: - Token usage

    /// Reading a transcript is the heaviest per-event work in the app, and tool
    /// events arrive several times a second. Ten seconds is frequent enough for
    /// a number the user glances at, and reads are incremental so nothing is
    /// lost by skipping a scan — the next one picks up everything since.
    private let usageThrottle = PerKeyThrottle(interval: 10)

    /// Resolved rollout path per Codex session. Finding it means enumerating
    /// `~/.codex/sessions`, so it is done once per session, not once per event.
    private var codexPathBySession: [String: String] = [:]

    private func feedUsage(for event: AgentEvent) {
        switch event.agentKind {
        case .claude:
            // Claude's Stop is handled in refineDoneIfQuestion, which already
            // reads this file — feeding here too would double the IO.
            guard event.eventName != "Stop" else { return }
            guard usageThrottle.shouldRun(event.sessionId, now: Date()) else { return }
            guard let path = transcriptPath(for: event) else { return }
            readClaudeUsage(at: path, creditingSession: event.sessionId)
        case .codex:
            feedCodexUsage(for: event)
        default:
            // The other nine agents write no transcript we can read, so their
            // sessions keep `tokens == nil` — unknown, deliberately not zero.
            return
        }
    }

    /// A finished subagent's tokens belong to the session that spawned it.
    /// `SubagentStop` maps to no state change, so this runs off the branch
    /// where `apply` returned nil.
    private func feedSubagentUsage(for event: AgentEvent) {
        guard event.eventName == "SubagentStop" || event.eventName == "subagentStop" else { return }
        guard event.agentKind == .claude || event.agentKind == .droid else { return }
        guard let agentId = event.subagentId, let parent = transcriptPath(for: event) else { return }
        let path = TranscriptReader.subagentTranscriptPath(
            parentTranscriptPath: parent, agentId: agentId)
        readClaudeUsage(at: path, creditingSession: event.sessionId)
    }

    /// Scans `path` for usage appended since the last scan and adds it to
    /// `sessionId`'s total. Offsets are held per path inside `TranscriptReader`,
    /// so a subagent file and its parent never double-count each other.
    private func readClaudeUsage(at path: String, creditingSession sessionId: String) {
        Task.detached(priority: .utility) { [weak self] in
            guard let delta = TranscriptReader.newUsageDelta(at: path) else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if delta.tokens > 0 {
                    self.store.addUsage(id: sessionId, tokens: delta.tokens, costUSD: delta.costUSD)
                    self.refresh()
                }
                self.reportRateLimit(delta.apiErrors, sessionId: sessionId)
            }
        }
    }

    /// Alerts when the agent gave up on a rate limit.
    ///
    /// Two filters, both deliberate. Only `.rateLimit`: a 529 overload means the
    /// provider is busy, not that your quota is gone, and conflating them would
    /// send people to check a limit they have not hit. Only the final attempt:
    /// earlier ones usually recover on their own — in real transcripts a single
    /// stall produced ten error records, of which nine resolved themselves.
    private func reportRateLimit(_ errors: [TranscriptAPIError], sessionId: String) {
        guard errors.contains(where: { $0.kind == .rateLimit && $0.isFinalAttempt }) else { return }
        announceRateLimit(sessionId: sessionId)
    }

    /// When each session last told the user it hit the limit. The same limit
    /// is reported twice — by `StopFailure` as it happens, and again by the
    /// error records the transcript scan finds after — and is one alert.
    private var rateLimitAnnounced: [String: Date] = [:]
    private static let rateLimitQuiet: TimeInterval = 600

    private func announceRateLimit(sessionId: String) {
        let now = Date()
        if let last = rateLimitAnnounced[sessionId], now.timeIntervalSince(last) < Self.rateLimitQuiet {
            return
        }
        rateLimitAnnounced[sessionId] = now
        // Same reason as `notifyIfNeeded`: a rate-limited task is put back in
        // line by the runner, which says so itself.
        guard !TaskQueueStore.shared.ownsSession(sessionId) else { return }
        let project = store.session(id: sessionId)?.projectName
            ?? sessionId
        NotificationManager.shared.notify(
            title: String(localized: "\(project) hit a rate limit"),
            body: String(localized: "The agent gave up after exhausting its retries."))
        SoundSettings.shared.play(.quota)
        // The notch carries the pattern a dismissed notification cannot:
        // three of these in an hour is a different day from one.
        rateLimits = rateLimits.filter { now.timeIntervalSince($0) <= 3600 } + [now]
        CardController.shared.raise(.rateLimited(count: rateLimits.count))
    }

    /// Rate limits in the last hour, for the moment that counts them.
    private var rateLimits: [Date] = []

    private func feedCodexUsage(for event: AgentEvent) {
        // Stop bypasses the throttle: the final turn's tokens land right before
        // it, and a throttled skip there would lose them for good.
        let isStop = event.eventName == "Stop"
        if !isStop, !usageThrottle.shouldRun(event.sessionId, now: Date()) { return }

        let sessionId = event.sessionId
        let project = event.project
        let cachedPath = codexPathBySession[sessionId]
        Task.detached(priority: .utility) { [weak self] in
            guard let path = cachedPath
                ?? TranscriptReader.codexRolloutPath(sessionId: sessionId, cwd: project) else { return }
            let tokens = TranscriptReader.newCodexUsageTokens(at: path) ?? 0
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.codexPathBySession[sessionId] = path
                guard tokens > 0 else { return }
                // Codex's rollout reports counts without a per-model breakdown,
                // so there is nothing to price — cost stays at zero rather than
                // being guessed.
                self.store.addUsage(id: sessionId, tokens: tokens, costUSD: 0)
                self.refresh()
            }
        }
    }

    // MARK: - Async refinements

    /// Reads the transcript off-thread to check whether the agent ended its turn
    /// by asking the user something; if so, corrects `.done` to `.waiting`.
    /// Either way, banks the turn's tokens and fires the single, final-state
    /// notification afterwards.
    private func refineDoneIfQuestion(event: AgentEvent, before: AgentState?, session: AgentSession) {
        let sessionId = event.sessionId
        let stateSince = session.stateSince
        guard let path = transcriptPath(for: event) else {
            notifyIfNeeded(before: before, session: session)
            return
        }
        // The alert waits only for the question check: a read of the last
        // 128 KB, taking no lock. Counting the turn's tokens is a scan from
        // the last offset — the whole file after a relaunch, 150 MB for a long
        // session — behind a lock every session shares; when the sound waited
        // for that too it came late, and when the next turn began in the
        // meantime the state had moved on and it never came at all.
        //
        // User-initiated, not utility: somebody is waiting to hear this, and
        // utility work is the first thing App Nap defers on a Mac that has
        // been left running.
        Task.detached(priority: .userInitiated) { [weak self] in
            let isQuestion = TranscriptReader.latestAssistantText(at: path)
                .map(QuestionDetector.looksLikeQuestion) ?? false
            await MainActor.run { [weak self] in
                guard let self else { return }
                if isQuestion {
                    self.store.refineState(id: sessionId, from: .done, to: .waiting, since: stateSince)
                }
                if let final = self.store.session(id: sessionId) {
                    self.notifyIfNeeded(before: before, session: final)
                }
                self.refresh()
            }
            // The turn just ended either way — bank whatever it burned, at
            // the priority bookkeeping deserves.
            Task.detached(priority: .utility) { [weak self] in
                guard let delta = TranscriptReader.newUsageDelta(at: path) else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if delta.tokens > 0 {
                        self.store.addUsage(id: sessionId, tokens: delta.tokens, costUSD: delta.costUSD)
                        self.refresh()
                    }
                    self.reportRateLimit(delta.apiErrors, sessionId: sessionId)
                }
            }
        }
    }

    /// Antigravity's titles come from its own conversation database rather
    /// than a transcript. One small indexed query, but hook events arrive
    /// several a second, so it is throttled; and it is asked again after a
    /// title is found, because Antigravity names a conversation a moment
    /// after it starts and may rename it as it goes.
    private let titleThrottle = PerKeyThrottle(interval: 15)

    private func resolveTitle(for event: AgentEvent) {
        if event.agentKind == .antigravity {
            resolveAntigravityTitle(for: event)
            return
        }
        // Claude Code names a session after its first exchange, and it can be
        // renamed at any time, so a title found is still asked about again.
        let sessionId = event.sessionId
        let isClaude = event.agentKind == .claude
        let known = store.session(id: sessionId)?.title
        guard known == nil || (isClaude && titleThrottle.shouldRun(sessionId, now: Date())),
              let path = transcriptPath(for: event) else { return }
        Task.detached(priority: .utility) { [weak self] in
            // The first prompt stands in until there is a name, and never
            // replaces one.
            let title = (isClaude ? SessionTitle.name(at: path) : nil)
                ?? (known == nil ? TranscriptReader.title(at: path) : nil)
            guard let title, title != known else { return }
            await MainActor.run { [weak self] in
                // Renamed in the notch while this was reading.
                guard let self, self.store.session(id: sessionId)?.title == known else { return }
                self.store.updateTitle(id: sessionId, title: title)
                self.refresh()
            }
        }
    }

    private func resolveAntigravityTitle(for event: AgentEvent) {
        let sessionId = event.sessionId
        guard titleThrottle.shouldRun(sessionId, now: Date()) else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let title = AntigravityConversations.title(conversationId: sessionId) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.store.session(id: sessionId)?.title != title else { return }
                self.store.updateTitle(id: sessionId, title: title)
                self.refresh()
            }
        }
    }

    /// Reading the transcript tail to detect a `/model` switch is expensive
    /// (128 KB read plus a JSON parse per line). The model rarely changes
    /// mid-session and its initial value already comes from the hook payload,
    /// so throttle this hard rather than running it on every event.
    private let modelResolveThrottle = PerKeyThrottle(interval: 30)

    private func resolveModel(for event: AgentEvent) {
        guard event.agentKind == .claude else { return }
        guard modelResolveThrottle.shouldRun(event.sessionId, now: Date()) else { return }
        let sessionId = event.sessionId
        guard let path = transcriptPath(for: event) else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let model = TranscriptReader.latestAssistantModel(at: path) else { return }
            await MainActor.run { [weak self] in
                self?.store.updateModel(id: sessionId, model: model)
                self?.refresh()
            }
        }
    }

    private func notifyIfNeeded(before: AgentState?, session: AgentSession) {
        guard session.state != before else { return }
        // A queued task's own session is still worth a remark in the notch
        // even when it is not worth a notification. `before == nil` is the
        // only honest reading of "started" — a session already `working` when
        // the app launched did not start just now.
        switch session.state {
        case .working where before == nil || before == .registered:
            CardController.shared.raise(
                .sessionStarted(agent: session.agentKind, project: session.workspace ?? session.project))
        case .waiting:
            CardController.shared.raise(
                .waitingOnYou(agent: session.agentKind, project: session.workspace ?? session.project))
        case .done:
            CardController.shared.raise(
                .turnFinished(agent: session.agentKind, project: session.workspace ?? session.project))
        default:
            break
        }
        // A queued task announces its own outcome, and does it better: the
        // runner knows whether the run hit a rate limit, timed out or simply
        // failed, none of which a state transition can tell apart. Alerting
        // here as well would report every task twice.
        guard !TaskQueueStore.shared.ownsSession(session.id) else { return }
        let project = session.displayName ?? TickerFormatter.agentLabel(for: session.agentKind)
        switch session.state {
        case .waiting:
            NotificationManager.shared.notify(
                title: String(localized: "\(project) needs input"),
                body: session.message ?? String(localized: "Waiting for you"))
            SoundSettings.shared.play(.waiting)
        case .done:
            // Ended on the limit a moment ago: that was already said, as the
            // quota alert. Calling it "finished" too would be wrong twice.
            if let limited = rateLimitAnnounced[session.id], Date().timeIntervalSince(limited) < 60 {
                break
            }
            NotificationManager.shared.notify(
                title: String(localized: "\(project) finished"),
                body: String(localized: "Agent completed its turn"))
            SoundSettings.shared.play(.done)
        default:
            break
        }
    }

    private func prune() {
        // Sessions that became done on the clock — their subagents back and
        // their own thread quiet — are announced exactly like a `Stop`.
        let finished = store.prune(now: Date())
        for session in finished {
            notifyIfNeeded(before: .working, session: session)
        }
        refreshArchived()
        let current = listed
        guard current != sessions else {
            // Nothing changed, but time did — and the ambient remarks are about
            // how long nothing has changed *for*, which only a tick can notice.
            // The rest of `refresh` is a function of the list itself and would
            // be recomputing the same answer, so only this part runs.
            CardController.shared.consider(sessions: current)
            return
        }
        refresh()
    }

    private func refresh() {
        sessions = listed
        StatusBarController.shared.updateStatus(sessions)
        CardController.shared.consider(sessions: sessions)
        publishPast()
    }
}

extension AppDaemon {
    /// Closes the listen socket and unlinks its path. Called at termination so
    /// the next launch binds cleanly; until then hooks fall back to the queue.
    func stopServer() {
        server.stop()
    }
}
