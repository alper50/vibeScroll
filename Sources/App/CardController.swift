import Foundation
import VibeScrollCore

/// Turns session activity into card impressions, and owns manual navigation.
///
/// The daemon calls `consider(sessions:)` on every refresh (which is often —
/// several times a second under load). All pacing lives in `CardScheduler`, so
/// this type stays a thin translation layer: resolve the topic, ask the
/// scheduler, hand the winner to the window.
@MainActor
final class CardController: ObservableObject {
    static let shared = CardController()

    /// The card currently on screen, or `nil` when nothing is showing.
    @Published private(set) var current: InfoCard?
    /// Sessions that justified the current card, for the card's context line.
    @Published private(set) var context: [AgentSession] = []

    /// A remark about something that just happened, laid over whatever card
    /// was showing. Clears itself; the card underneath comes back.
    @Published private(set) var moment: Moment?

    /// Set once the user presses Next, cleared when they dismiss.
    ///
    /// Pressing Next is an explicit "I am reading this". While it is set, an
    /// automatic card must not replace what is on screen — otherwise the
    /// surface would yank itself out from under the person using it. Cards no
    /// longer auto-dismiss, so `dismiss()` is the only thing that clears it.
    @Published private(set) var isBrowsing = false

    /// Show the visible card belongs to. Manual navigation stays inside it
    /// until its material runs out.
    private var activeCategory: CardCategory?

    /// What the card page is showing: a card, or the show picker.
    enum Mode { case card, categories }
    @Published private(set) var mode: Mode = .card

    /// Every live session, refreshed by the daemon. Kept up to date even while
    /// the panel is hidden so opening the list is instant and never stale.
    @Published private(set) var sessions: [AgentSession] = []
    /// Closed or long quiet: listed under the live ones, and nothing else.
    @Published private(set) var pastSessions: [AgentSession] = []

    func showPast(_ sessions: [AgentSession]) {
        if pastSessions != sessions { pastSessions = sessions }
    }

    /// Master switch, mirrored into Settings.
    @Published var enabled: Bool = (UserDefaults.standard.object(forKey: enabledKey) as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            // The gate is reset alongside the scheduler: a session that
            // started while cards were off should not count against the first
            // moment after they come back.
            if !enabled { dismissCard() } else { scheduler.reset(); momentGate.reset() }
        }
    }

    private static let enabledKey = "vibescroll.cardsEnabled"

    /// Starts from what was read in earlier runs, so a relaunch carries on
    /// through the catalogue instead of opening on the same first card.
    private let scheduler = CardScheduler(history: CardHistory.load(),
                                          orderSeed: CardHistory.orderSeed)
    private var momentGate = MomentGate()
    private var momentExpiry: DispatchWorkItem?

    /// Applies a pacing policy (Settings exposes a "calm / normal / eager" preset).
    func apply(policy: CardScheduler.Policy) {
        scheduler.update(policy: policy)
    }

    // MARK: - Automatic

    /// Called on every session refresh. Cheap and idempotent: the scheduler
    /// rejects almost every call, which is the point.
    ///
    /// The agent's activity decides *when* a card may appear — its topic has to
    /// hold for the dwell and clear its own cooldown — and the whole catalogue
    /// is the pool, least recently shown first, so the shows take turns.
    func consider(sessions: [AgentSession], now: Date = Date()) {
        // Recorded before any gate: the sessions list must stay live even when
        // cards are paused or the user is browsing.
        let wasEmpty = self.sessions.isEmpty
        self.sessions = sessions
        // A first session brings a notch put away by hand back.
        if wasEmpty, !sessions.isEmpty {
            suppressed = false
            syncPanel()
        }
        // Read before the gates below, and deliberately not remembered past
        // them: "they have all just stopped" is true for a moment, and a gate
        // that held it would have the notch announce it once cards came back on
        // — about something that finished half an hour ago.
        let justWentQuiet = noteWorkingCount(sessions, now: now)

        guard enabled, !isBrowsing, mode == .card else { return }
        raiseMilestones(sessions, justWentQuiet: justWentQuiet, now: now)
        guard let topic = CategoryResolver.aggregate(sessions) else { return }
        // `aggregate` already picked the session; find it again for the dwell
        // clock and the context line.
        let relevant = sessions.filter { $0.state == .working && $0.topic == topic }
        guard let leader = relevant.max(by: { $0.topicSince < $1.topicSince }) else { return }

        let candidates = ContentStore.shared.allCards
        guard !candidates.isEmpty else { return }

        guard let card = scheduler.next(
            topic: topic, topicSince: leader.topicSince, candidates: candidates, now: now
        ) else { return }

        activeCategory = card.category
        present(card, context: relevant, automatic: true)
    }

    // MARK: - Manual

    /// Advances to the next card. Answers to none of the pacing gates: the user
    /// asked, so they get one. Keeps the existing context line — the agent is
    /// still doing whatever it was doing.
    func showNext(now: Date = Date()) {
        guard let card = scheduler.advance(
            from: ContentStore.shared.allCards,
            category: activeCategory,
            excluding: current?.id,
            now: now
        ) else { return }

        isBrowsing = true
        // Manual reads count: a card browsed to now won't resurface
        // automatically inside its repeat window.
        scheduler.recordShown(card, now: now)
        present(card, context: context, automatic: false)
    }

    /// What the session list should say about quota, one entry per provider,
    /// or none when there is nothing honest to say — the probes are off, or
    /// nothing on screen is covered by them. Recomputed on read: both inputs are already published,
    /// and the alternative is a third copy of them to keep in step.
    var quotaSummaries: [QuotaSummary.Summary] {
        QuotaSummary.summarise(sessions: sessions, snapshots: QuotaReadings.snapshots)
    }

    /// Shows that actually have cards, with their counts.
    ///
    /// Empty categories are left out rather than shown disabled: a picker whose
    /// rows do nothing teaches the user to distrust the rest of them, and which
    /// shows have content is the backend's business to change, not something
    /// worth reporting as a gap here.
    var browsableCategories: [(category: CardCategory, count: Int)] {
        CardCategory.allCases.compactMap { category in
            let count = ContentStore.shared.cards(for: category).count
            return count > 0 ? (category, count) : nil
        }
    }

    /// Opens the topic picker from the card's category badge.
    func showCategories() {
        guard !browsableCategories.isEmpty else { return }
        mode = .categories
        suppressed = false
        syncPanel()
    }

    /// Jumps to a show the user picked.
    ///
    /// Manual navigation, like `showNext`, and it answers to none of the pacing
    /// gates for the same reason: they exist to stop the surface talking over
    /// you, and this is you asking. `isBrowsing` is set so an automatic card
    /// cannot replace what was just requested, and the pick counts as seen.
    ///
    /// `activeCategory` moves too, so the Next button carries on inside the show
    /// that was chosen.
    func showCategory(_ category: CardCategory, now: Date = Date()) {
        let candidates = ContentStore.shared.cards(for: category)
        // Being inside its repeat window is not a reason to refuse a show
        // somebody explicitly asked for. Same escape as `advance`'s last tier,
        // which is what stops Next dead-ending once the catalogue has been seen.
        guard let card = scheduler.pick(from: candidates, now: now)
                ?? scheduler.leastRecentlyShown(in: candidates, now: now)
        else { return }

        activeCategory = category
        isBrowsing = true
        scheduler.recordShown(card, now: now)
        present(card, context: context, automatic: false)
    }

    /// Shows a card immediately, bypassing every gate. Used by the Settings
    /// preview button — it must not consume the real pacing budget, so it does
    /// not go through the scheduler at all.
    func preview(_ card: InfoCard) {
        activeCategory = card.category
        present(card, context: [], automatic: false)
        // The notch does not open for cards by itself, but a preview is
        // somebody asking to see one.
        if NotchDisplay.shared.notchAvailable {
            NotchWindowController.shared.expand(page: .card)
        }
    }

    /// Working sessions at the last refresh, for the edge where the last one
    /// stops.
    private var previousWorkingCount = 0
    /// When the last working session stopped — or, on a machine where nothing
    /// has started yet, when the app first looked. `nil` while an agent is up.
    private var quietSince: Date?
    /// Quiet milestones already remarked on, forgotten as soon as work resumes.
    private var quietMilestonesShown: Set<Int> = []

    /// Updates the quiet clock. Returns whether the last working session
    /// stopped on *this* refresh.
    ///
    /// Only `working` counts. A session sitting in `waiting` has stopped for as
    /// long as you have taken to answer it, which is not the room going quiet —
    /// it is the room waiting for you, and the notch already says that.
    private func noteWorkingCount(_ sessions: [AgentSession], now: Date) -> Bool {
        let working = sessions.filter { $0.state == .working }.count
        defer { previousWorkingCount = working }

        guard working == 0 else {
            quietSince = nil
            quietMilestonesShown.removeAll()
            return false
        }
        if quietSince == nil { quietSince = now }
        return previousWorkingCount > 0
    }

    /// Thresholds worth remarking on. All floored to a whole step so the key is
    /// stable — the gate rate-limits per key, and a key that changed every
    /// second would defeat it.
    private func raiseMilestones(
        _ sessions: [AgentSession], justWentQuiet: Bool, now: Date
    ) {
        let live = sessions.filter { $0.state == .working || $0.state == .waiting }
        if live.count >= 3 {
            raise(.crowd(count: live.count), now: now)
        }
        if let oldest = sessions.map(\.createdAt).min() {
            let hours = Int(now.timeIntervalSince(oldest) / 3600)
            if hours >= 3 { raise(.longHaul(hours: hours), now: now) }
        }
        // Worth saying while the sessions are still listed to point at. Once
        // they have been pruned there is nothing left to have stopped.
        if justWentQuiet, !sessions.isEmpty {
            raise(.allQuiet(count: sessions.count), now: now)
        }
        raiseQuietCheckIn(now: now)
    }

    /// The notch making conversation when there is nothing to report.
    ///
    /// A milestone is recorded only once it actually got through: one the gate
    /// swallowed has not been made, and marking it made would skip it for good.
    private func raiseQuietCheckIn(now: Date) {
        guard let quietSince else { return }
        let minutes = Int(now.timeIntervalSince(quietSince) / 60)
        guard let milestone = Moment.quietMilestones.last(where: { $0 <= minutes }),
              !quietMilestonesShown.contains(milestone)
        else { return }
        if raise(.stillHere(quietForMinutes: milestone), now: now) {
            quietMilestonesShown.insert(milestone)
        }
    }

    // MARK: - Moments

    /// Shows a moment, if the gate lets it through.
    ///
    /// Answers to the same switches a card does — off means off, and somebody
    /// reading a card they asked for should not have it covered. The session
    /// list is left alone for the same reason: it is a thing being used.
    @discardableResult
    func raise(_ moment: Moment, now: Date = Date()) -> Bool {
        guard enabled, !isBrowsing, mode == .card else { return false }
        // A panel put away by hand stays away for small talk. News earns its
        // way back on screen; a check-in has not earned anything.
        if moment.isAmbient, suppressed { return false }
        guard momentGate.admit(moment, now: now) else { return false }

        self.moment = moment
        // Like a card: something worth saying is a reason to be back on screen.
        if !moment.isAmbient { suppressed = false }
        syncPanel()

        momentExpiry?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { self.clearMoment() } }
        momentExpiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + momentGate.policy.dwell, execute: work)
        return true
    }

    private func clearMoment() {
        guard moment != nil else { return }
        moment = nil
        // Straight back to whatever was underneath, which `syncPanel` works
        // out on its own — a card, or nothing at all.
        syncPanel()
    }

    // MARK: - Modes

    /// Back to the card from the show picker.
    func showCard() {
        mode = .card
        syncPanel()
    }

    /// Whether there is a card to go back to from the show picker.
    var hasCardBehind: Bool { current != nil }

    /// Opens the list from the menu bar, in the notch.
    func openSessions() {
        guard current != nil || !sessions.isEmpty, NotchDisplay.shared.notchAvailable else { return }
        suppressed = false
        syncPanel()
        NotchWindowController.shared.expand(page: .sessions)
    }

    /// Menu bar toggle: away if it is up, back if it is not.
    func togglePanel() {
        if suppressed || !NotchWindowController.shared.isVisible {
            suppressed = false
            syncPanel()
        } else {
            hidePanel()
        }
    }

    func focus(_ session: AgentSession) {
        SessionFocus.focus(session)
    }

    /// Closes the card and leaves the notch as it was: dismissing what you
    /// have read should not also take away the status you were glancing at.
    func dismissCard() {
        current = nil
        context = []
        momentExpiry?.cancel()
        moment = nil
        activeCategory = nil
        isBrowsing = false
        mode = .card
        syncPanel()
    }

    /// Puts the notch away until something happens. The menu's escape hatch.
    func hidePanel() {
        current = nil
        context = []
        momentExpiry?.cancel()
        moment = nil
        activeCategory = nil
        isBrowsing = false
        mode = .card
        suppressed = true
        syncPanel()
    }

    /// vibeScroll was opened again while already running. With the menu bar
    /// icon hidden while the notch shows, that is the way back after the
    /// notch has been hidden by hand.
    func reveal() {
        suppressed = false
        syncPanel()
    }

    /// The notch closed. Whatever was being browsed there has been put down,
    /// so automatic cards may come again.
    func endBrowsing() {
        guard isBrowsing || mode != .card else { return }
        isBrowsing = false
        mode = .card
        syncPanel()
    }

    /// The notch came or went with a display.
    func notchAvailabilityChanged() {
        NotchWindowController.shared.collapse()
        if let current { notchCardContentHeight = Self.measure(current, context: context) }
        syncPanel()
    }

    /// Set by `hidePanel`, cleared the moment anything new happens. A panel
    /// dismissed by hand should stay away, but not for ever: the next agent to
    /// start is a new reason to be on screen.
    private var suppressed = false

    // MARK: - On screen

    /// The single place the notch, and the menu bar icon standing in for it,
    /// is shown or hidden.
    ///
    /// The notch is up whenever it has not been put away by hand. When there
    /// is nothing to show it is only the notch — no wings, nothing drawn
    /// beside the camera — and costs nothing, while hovering it still opens
    /// the sessions and tasks behind it. With no notched display connected
    /// there is no island, and the menu bar icon is the way in.
    private func syncPanel() {
        let notch = NotchDisplay.shared.notchAvailable
        StatusBarController.shared.setVisible(!notch)
        NotchWindowController.shared.setVisible(notch && !suppressed)
    }

    /// Puts the notch on screen at launch.
    ///
    /// `consider` only syncs when the session list crosses between empty and
    /// not, which never happens on a quiet machine — so without this the notch
    /// would wait for the first agent.
    func start() {
        syncPanel()
        greetOnFirstRun()
    }

    private static let welcomedKey = "vibescroll.welcomed"

    /// Once ever, and not on the same turn as the window appearing — the
    /// notch is still sliding in.
    private func greetOnFirstRun() {
        guard !UserDefaults.standard.bool(forKey: Self.welcomedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.welcomedKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            MainActor.assumeIsolated { _ = CardController.shared.raise(.welcome) }
        }
    }

    /// The visible card's height at the notch island's width, measured once
    /// when it arrives.
    ///
    /// With the finished text rather than whatever the typewriter has shown so
    /// far, so the page is the right size before the first letter and never
    /// grows while the card writes itself out.
    private(set) var notchCardContentHeight: Double = CardLayout.maxCardHeight

    private static func measure(_ card: InfoCard, context: [AgentSession]) -> Double {
        CardMeasure.contentHeight(
            of: card, context: context,
            width: NotchLayout.contentWidth(notchWidth: NotchDisplay.shared.notch?.notchWidth
                                            ?? NotchLayout.fallbackNotchWidth))
    }

    /// `automatic` is a card the scheduler chose rather than one somebody asked
    /// for. Only those raise the notch's badge.
    private func present(_ card: InfoCard, context: [AgentSession], automatic: Bool) {
        notchCardContentHeight = Self.measure(card, context: context)
        // Every way a card reaches the screen — automatic, Next, the picker —
        // comes through here, having just been recorded as shown. Saved here
        // once, so no path can forget to.
        CardHistory.save(scheduler.history)
        current = card
        self.context = context
        mode = .card
        suppressed = false
        syncPanel()
        NotchWindowController.shared.cardArrived(card, automatic: automatic)
    }
}
