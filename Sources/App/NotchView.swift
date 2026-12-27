import SwiftUI
import VibeScrollCore

/// Pins the island to the top of its fixed window, centred on the notch.
struct NotchRootView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        VStack(spacing: 0) {
            if let notch = model.geometry {
                NotchIslandView(model: model, notch: notch)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Black glass, whatever the system appearance: semantic colours then
        // resolve light-on-dark, so the shared rows and the card read here
        // without a second copy of any of them.
        .environment(\.colorScheme, .dark)
    }
}

/// The black island around the notch.
///
/// Closed, it is the notch plus a wing either side: the session quota on the
/// left, the running agents on the right. A wing with nothing to show folds
/// into the notch. Hovering opens it into three pages; so does a click, which
/// also keeps it open. Only its shape moves — the window never resizes.
///
/// Cheap by construction. Black is a fill, not a material; the closed island
/// has no clock of its own and redraws only when the quota or the agents
/// change; nothing inside the open pages exists while it is closed.
struct NotchIslandView: View {
    @ObservedObject var model: NotchModel
    let notch: NotchScreen

    @ObservedObject private var cards = CardController.shared
    @ObservedObject private var usage = UsageProbe.shared
    @ObservedObject private var antigravityUsage = AntigravityUsageProbe.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var controller: NotchWindowController { .shared }
    private var top: Double { notch.notchHeight }

    /// The frame: the open island plus room for a wing to grow. The shape is
    /// inset from it.
    private var width: Double { NotchLayout.frameWidth(notchWidth: notch.notchWidth) }

    var body: some View {
        let island = model.island(notch: notch)
        let expanded = model.state == .expanded
        let shape = NotchShape(topRadius: 8,
                               bottomRadius: expanded ? 22 : max(10, top * 0.4),
                               leading: island.leading, trailing: island.trailing)
        return ZStack(alignment: .top) {
            shape.fill(Color.black)
            VStack(spacing: 0) {
                notchRow
                    .frame(width: NotchLayout.islandWidth(notchWidth: notch.notchWidth), height: top)
                    .contentShape(Rectangle())
                    .onTapGesture { controller.toggle() }
                // Laid out at full size the whole time they exist and simply
                // uncovered as the island grows over them — a curtain rather
                // than a fade-in, which is what makes it read as the notch
                // opening instead of a panel appearing inside it.
                if model.pagesMounted {
                    NotchPagesView(model: model, width: NotchLayout.contentWidth(notchWidth: notch.notchWidth))
                        .opacity(expanded ? 1 : 0)
                        // Settles into place with the island's overshoot
                        // rather than sitting dead still inside a moving shape.
                        .scaleEffect(expanded ? 1 : 0.94, anchor: .top)
                        .allowsHitTesting(expanded)
                        .frame(width: NotchLayout.openWidth(notchWidth: notch.notchWidth), alignment: .top)
                }
            }
        }
        .frame(width: width, height: island.height, alignment: .top)
        .clipShape(shape)
        .contentShape(shape)
        .onHover { controller.hoverChanged($0) }
        // Into the notch when hidden: up and out, as it came.
        .offset(y: model.shown ? 0 : -island.height)
        .animation(reduceMotion ? nil : (expanded ? NotchWindowController.openSpring
                                                 : NotchWindowController.closeSpring),
                   value: model.state)
        .animation(reduceMotion ? nil : NotchWindowController.foldSpring, value: model.hasLeftContent)
        .animation(reduceMotion ? nil : NotchWindowController.foldSpring, value: model.hasRightContent)
        .animation(reduceMotion ? nil : NotchWindowController.foldSpring, value: model.agentWingGrowth)
        .animation(reduceMotion ? nil : NotchWindowController.foldSpring, value: model.quotaWingGrowth)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: model.shown)
        .animation(reduceMotion ? nil : NotchWindowController.pageSpring, value: model.page)
    }

    // MARK: - Closed

    /// Each wing is a fixed slot, whatever is in it. An empty view given a
    /// frame takes no room in a stack, so a wing with nothing to show used to
    /// vanish from the row and the other slid half a wing towards the middle —
    /// straight behind the camera.
    private func wingSlot<Content: View>(alignment: Alignment = .center,
                                         @ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: alignment) {
            Color.clear
            content()
        }
        // Aligned as well as sized: content wider than the slot (the agent
        // chips, once the wing has grown) overflows away from the camera
        // rather than half of it sliding in behind it.
        .frame(width: NotchLayout.wing, height: top, alignment: alignment)
    }

    private var notchRow: some View {
        HStack(spacing: 0) {
            // Hugging the notch, like the chips opposite, and overflowing
            // outward when two of them are wider than the slot.
            wingSlot(alignment: .trailing) { quota.padding(.trailing, NotchLayout.AgentChip.inset) }
                // Each side fades with its wing rather than being cut by it.
                .opacity(model.hasLeftContent || model.state == .expanded ? 1 : 0)

            Color.clear.frame(width: notch.notchWidth, height: top)

            // Hugging the notch rather than centred: with subagents counted
            // too the row is nearly the wing's width, and centred it ran off
            // the outer edge.
            wingSlot(alignment: .leading) { agents.padding(.leading, NotchLayout.AgentChip.inset) }
                .opacity(model.hasRightContent || model.state == .expanded ? 1 : 0)
        }
        .padding(.horizontal, NotchLayout.edgeInset)
    }

    /// A chip per provider with a quota reading: the agent's icon inside a
    /// ring of how much is used, and the percentage — so Claude's figure and
    /// Antigravity's are told apart at a glance. A waiting card's dot rides
    /// on the outermost one.
    @ViewBuilder
    private var quota: some View {
        if model.showsQuota {
            let badges = model.quotaBadges
            HStack(spacing: NotchLayout.AgentChip.spacing) {
                ForEach(Array(badges.enumerated()), id: \.element.kind) { index, badge in
                    QuotaChipView(badge: badge)
                        .overlay(alignment: .topLeading) {
                            if index == 0 {
                                unreadDot(on: model.inbox.hasUnread).offset(x: -4)
                            }
                        }
                        .help(Text(verbatim: Self.quotaTooltip(for: badge)))
                        .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
                }
            }
            .fixedSize()
            .animation(reduceMotion ? nil : NotchWindowController.foldSpring, value: badges)
        }
    }

    /// "Antigravity · Gemini 23% · Claude 0%": every pool, not just the one
    /// on the chip.
    private static func quotaTooltip(for badge: NotchLayout.QuotaBadge) -> String {
        let windows = QuotaReadings.snapshots
            .first { QuotaSummary.coveredKinds(provider: $0.provider).contains(badge.kind) }?
            .windows ?? [badge.window]
        return ([TickerFormatter.agentLabel(for: badge.kind)]
                + windows.map { "\($0.label) \($0.percentUsed)%" })
            .joined(separator: " \u{00B7} ")
    }

    /// A waiting card, marked on whatever is already there — never a mark of
    /// its own, which would keep a wing out just to say "there is a card" on
    /// an island that is otherwise idle. The card tab in the open island
    /// carries the same dot.
    @ViewBuilder
    private func unreadDot(on: Bool) -> some View {
        if on {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.5))
                .offset(x: 2, y: -1)
                .transition(.scale.combined(with: .opacity))
        }
    }

    /// A chip per agent — its app icon, or a monogram when the app is not
    /// installed, and its own count — so a Claude session beside an
    /// Antigravity one reads as one of each. A chip turns orange while one of
    /// its sessions is waiting for you. The wing grows to fit; see
    /// `NotchLayout.agentWingGrowth`.
    @ViewBuilder
    private var agents: some View {
        if let summary = model.agents {
            let wing = NotchLayout.agentWing(for: summary)
            HStack(spacing: NotchLayout.AgentChip.spacing) {
                ForEach(Array(wing.chips.enumerated()), id: \.element.kind) { index, chip in
                    AgentChipView(chip: chip)
                        // No ring to carry the card's dot: it rides on the
                        // first chip.
                        .overlay(alignment: .topTrailing) {
                            if index == 0 {
                                unreadDot(on: model.inbox.hasUnread && !model.showsQuota)
                                    .offset(x: 1, y: -1)
                            }
                        }
                        .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
                }
                if wing.overflow > 0 {
                    HStack(spacing: NotchLayout.AgentChip.subagentSpacing) {
                        Text(verbatim: "+\(wing.overflow)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.75))
                        if wing.overflowSubagents > 0 {
                            SubagentCount(count: wing.overflowSubagents)
                        }
                    }
                    .frame(width: NotchLayout.AgentChip.overflowWidth(wing.overflow,
                                                                      subagents: wing.overflowSubagents),
                           height: NotchLayout.AgentChip.height)
                    .background(Capsule().fill(Color(white: 0.12)))
                    .transition(.opacity)
                }
            }
            // Its natural width: the wing has already grown to hold it.
            .fixedSize()
            .help(Text(verbatim: summary.breakdown
                .map { agent in
                    "\(TickerFormatter.agentLabel(for: agent.kind)) \(agent.count)"
                        + (agent.subagents > 0
                           ? " (" + String(localized: "\(agent.subagents) subagents running") + ")" : "")
                }
                .joined(separator: " \u{00B7} ")))
            .animation(reduceMotion ? nil : NotchWindowController.foldSpring, value: wing)
        }
    }
}

/// Subagents, as a branch and a number: quieter than the session count beside
/// it, because three subagents are still one session's work.
struct SubagentCount: View {
    let count: Int

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 8, weight: .bold))
            Text(verbatim: "\(count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .foregroundStyle(.white.opacity(0.55))
    }
}

/// One agent in the notch's right wing: a soft capsule holding its icon, how
/// many of its sessions are live, and — when it has any — its own subagents.
struct AgentChipView: View {
    let chip: NotchLayout.AgentCount

    private typealias Size = NotchLayout.AgentChip

    var body: some View {
        let waiting = chip.waiting > 0
        HStack(spacing: 0) {
            AgentIconView(kind: chip.kind)
                .frame(width: Size.icon, height: Size.icon)
            Text(verbatim: "\(chip.count)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(waiting ? Color.orange : .white)
                .padding(.leading, Size.gap)
            if chip.subagents > 0 {
                SubagentCount(count: chip.subagents)
                    .padding(.leading, Size.subagentSpacing)
                    .transition(.opacity)
            }
        }
        .padding(.leading, Size.leadingPad)
        .frame(width: Size.width(count: chip.count, subagents: chip.subagents),
               height: Size.height, alignment: .leading)
        // The rim is a capsule showing 1pt round a smaller one, both opaque
        // (the island is always black, so these are the translucent tints
        // already flattened onto it). A stroked capsule here left slivers of
        // its rim standing off both ends.
        .background(
            ZStack {
                Capsule().fill(waiting ? Self.waitingRim : Self.rim)
                Capsule().fill(waiting ? Self.waitingFill : Self.fill).padding(1)
            }
        )
        .animation(.easeInOut(duration: 0.2), value: chip)
    }

    private static let fill = Color(white: 0.12)
    private static let rim = Color(white: 0.19)
    private static let waitingFill = Color(red: 0.20, green: 0.11, blue: 0.0)
    private static let waitingRim = Color(red: 0.72, green: 0.42, blue: 0.0)

}

/// The agent's own app icon when it is installed; otherwise a monogram the
/// same size, so every chip is the same shape and a missing app never turns
/// into a long word squeezed into the notch.
struct AgentIconView: View {
    let kind: AgentKind

    var body: some View {
        if let image = AgentIcon.image(for: kind) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
        } else {
            GeometryReader { proxy in
                RoundedRectangle(cornerRadius: proxy.size.width * 0.28, style: .continuous)
                    .fill(Color.white.opacity(0.22))
                    .overlay(
                        Text(verbatim: AgentIcon.monogram(for: kind))
                            .font(.system(size: proxy.size.width * 0.54, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    )
            }
        }
    }
}

/// One provider's quota in the notch's left wing, in the same capsule as an
/// agent chip: its agent's icon inside a ring of how much is used, then the
/// percentage. Coloured by the provider's own severity, and red at 100%.
struct QuotaChipView: View {
    let badge: NotchLayout.QuotaBadge

    private typealias Size = NotchLayout.QuotaChip

    private var window: QuotaWindow { badge.window }
    private var fraction: Double { min(max(Double(window.percentUsed) / 100, 0), 1) }

    private var colour: Color {
        if window.isExhausted { return .red }
        switch window.severity {
        case .critical: return .red
        case .warning: return .orange
        case .normal, .unknown: return .white
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: Size.ringLine)
                Circle()
                    .inset(by: Size.ringLine / 2)
                    .trim(from: 0, to: fraction)
                    .stroke(colour, style: StrokeStyle(lineWidth: Size.ringLine, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                AgentIconView(kind: badge.kind)
                    .frame(width: Size.icon, height: Size.icon)
            }
            .frame(width: Size.ring, height: Size.ring)
            (Text(verbatim: "\(window.percentUsed)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
             + Text(verbatim: "%")
                .font(.system(size: 8, weight: .semibold, design: .rounded)))
                .monospacedDigit()
                .foregroundStyle(colour == .white ? Color.white : colour)
                .padding(.leading, Size.gap)
        }
        .padding(.leading, Size.leadingPad)
        .frame(width: Size.width(percent: window.percentUsed),
               height: NotchLayout.AgentChip.height, alignment: .leading)
        .background(
            ZStack {
                Capsule().fill(Color(white: 0.19))
                Capsule().fill(Color(white: 0.12)).padding(1)
            }
        )
        .animation(.easeInOut(duration: 0.3), value: window.percentUsed)
    }
}

// MARK: - Open

/// The three pages under the tab row.
///
/// One page at a time, sliding in the direction the tabs read — dragging
/// sideways does the same. Only the visible page exists, so the card's
/// typewriter starts when the card is actually looked at.
struct NotchPagesView: View {
    @ObservedObject var model: NotchModel
    let width: Double
    @ObservedObject private var cards = CardController.shared
    @ObservedObject private var tasks = TaskQueueStore.shared
    @ObservedObject private var sharer = SessionSharer.shared

    var body: some View {
        VStack(spacing: 0) {
            tabs.frame(width: width, height: NotchLayout.tabBarHeight)
            ZStack(alignment: .top) {
                page
                    .frame(width: width, height: pageHeight, alignment: .top)
                    .id(model.page)
                    .transition(slide)
            }
            .frame(width: width, height: pageHeight, alignment: .top)
            .clipped()
            .overlay { if model.dropTargeted { dropHint } }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onEnded { value in
                        if value.translation.width < -40 { NotchWindowController.shared.swipe(forward: true) }
                        else if value.translation.width > 40 { NotchWindowController.shared.swipe(forward: false) }
                    }
            )
        }
    }

    private var pageHeight: Double {
        NotchLayout.clampedPageHeight(model.pageHeight(model.page))
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.black.opacity(0.85))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .overlay(Label("Drop to import the session", systemImage: "square.and.arrow.down")
                .font(.system(size: 11, weight: .medium)))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .allowsHitTesting(false)
    }

    private var slide: AnyTransition {
        let forward = model.forward
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            tab(.sessions, title: String(localized: "Sessions"),
                badge: cards.sessions.isEmpty ? nil : "\(cards.sessions.count)")
            tab(.card, title: String(localized: "Card"), dot: model.inbox.hasUnread)
            tab(.tasks, title: String(localized: "Tasks"),
                badge: pendingTasks > 0 ? "\(pendingTasks)" : nil)
            Spacer(minLength: 2)
            if model.page == .sessions {
                if sharer.importing {
                    ProgressView().controlSize(.mini).frame(width: 22, height: 22)
                } else {
                    Button {
                        NotchWindowController.shared.collapse()
                        sharer.chooseAndImport()
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Import a session somebody shared \u{2014} or drop it on the notch")
                }
            }
            Button {
                NotchWindowController.shared.collapse()
                SettingsWindowController.shared.show()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings \u{2014} right-click the notch for the rest of the menu")
        }
    }

    private var pendingTasks: Int {
        tasks.queue.tasks.filter { $0.status == .pending || $0.status == .running }.count
    }

    private func tab(_ page: NotchLayout.Page, title: String,
                     badge: String? = nil, dot: Bool = false) -> some View {
        let selected = model.page == page
        return Button { NotchWindowController.shared.select(page) } label: {
            HStack(spacing: 4) {
                Text(verbatim: title).font(.system(size: 11, weight: selected ? .semibold : .regular))
                if let badge {
                    Text(verbatim: badge)
                        .font(.system(size: 9, weight: .semibold))
                        .monospacedDigit()
                        .opacity(0.6)
                }
                if dot {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(.white.opacity(selected ? 0.95 : 0.55))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(selected ? 0.12 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var page: some View {
        switch model.page {
        case .sessions:
            SessionListView(onFocus: { NotchWindowController.shared.collapse() })
                .padding(.horizontal, 8)
                .padding(.vertical, NotchModel.pageInset / 2)
        case .card:
            NotchCardPage(model: model)
        case .tasks:
            NotchTasksPage()
        }
    }
}

/// The card, the show list, the moment, or an invitation to pick a show.
struct NotchCardPage: View {
    @ObservedObject var model: NotchModel
    @ObservedObject private var cards = CardController.shared
    @StateObject private var typewriter = TypewriterModel()

    var body: some View {
        if cards.mode == .categories {
            VStack(alignment: .leading, spacing: CardLayout.listSpacing) {
                HStack(spacing: 6) {
                    Text("SHOWS")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    if cards.hasCardBehind {
                        iconButton("chevron.left", help: "Back to card") { cards.showCard() }
                    }
                }
                .frame(height: CardLayout.listHeaderHeight)
                CategoryListView()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, NotchModel.pageInset / 2)
        } else if let card = cards.current {
            cardBody(card).id(card.id)
        } else if let moment = cards.moment {
            VStack(alignment: .leading, spacing: 5) {
                Text(moment.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(moment.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
        } else {
            VStack(spacing: 8) {
                Text("No card right now")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("Pick a show") { cards.showCategories() }
                    .controlSize(.small)
                    .disabled(cards.browsableCategories.isEmpty)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The card, typed out once. Coming
    /// back to a card already read shows it whole.
    private func cardBody(_ card: InfoCard) -> some View {
        let reveal = TypewriterReveal(title: card.title, body: card.body)
        return CardBodyView(card: card, shown: reveal.text(after: typewriter.elapsed),
                            context: cards.context)
            .contentShape(Rectangle())
            .onTapGesture { typewriter.finish() }
            .onAppear {
                if model.revealedCardID == card.id {
                    // A fresh page has a fresh typewriter that has never been
                    // told how long this card is; `finish` alone would land it
                    // at zero and show nothing but the caret.
                    typewriter.run(duration: reveal.duration)
                    typewriter.finish()
                } else {
                    model.revealedCardID = card.id
                    typewriter.run(duration: reveal.duration)
                }
            }
    }
}

/// The queue at a glance: the same rows as Settings → Tasks, folded, with
/// the gate's reason under them and the way to the full list.
struct NotchTasksPage: View {
    @ObservedObject private var store = TaskQueueStore.shared
    @ObservedObject private var runner = TaskRunner.shared

    var body: some View {
        let tasks = store.queue.tasks.sorted { $0.order < $1.order }
        VStack(alignment: .leading, spacing: 4) {
            if tasks.isEmpty {
                VStack(spacing: 8) {
                    Text("No tasks yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Button("Add a task\u{2026}") { openTasks() }
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(tasks) { task in
                            TaskRowView(task: task, queue: store.queue) { EmptyView() }
                        }
                    }
                }
                HStack(spacing: 6) {
                    if runner.autopilot {
                        Text(verbatim: runner.currentDecision().summary)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button("All tasks\u{2026}") { openTasks() }
                        .buttonStyle(.link)
                        .font(.system(size: 10))
                }
                .frame(height: NotchModel.taskFooterHeight - 6)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, NotchModel.pageInset / 2)
    }

    private func openTasks() {
        NotchWindowController.shared.collapse()
        SettingsWindowController.shared.show(tab: .tasks)
    }
}

// MARK: - Shape

/// The notch's silhouette: flush with the top edge, with small concave flares
/// where it meets the menu bar and rounder corners underneath. Animating the
/// two radii is what makes opening read as the notch itself growing.
///
/// The flared-top approach follows claude-notch-tracker and pookify (both MIT).
struct NotchShape: Shape {
    var topRadius: Double
    var bottomRadius: Double
    /// How far each side is folded in from the frame's edge. The island is
    /// drawn in a frame of constant width, and a wing tucks away by insetting
    /// its side rather than resizing the frame — so it animates as the same
    /// shape shrinking, and nothing inside has to be laid out again.
    var leading: Double = 0
    var trailing: Double = 0

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(topRadius, bottomRadius), AnimatablePair(leading, trailing)) }
        set {
            topRadius = newValue.first.first
            bottomRadius = newValue.first.second
            leading = newValue.second.first
            trailing = newValue.second.second
        }
    }

    func path(in frame: CGRect) -> Path {
        let rect = CGRect(x: frame.minX + leading, y: frame.minY,
                          width: max(0, frame.width - leading - trailing), height: frame.height)
        let t = max(0, min(topRadius, rect.height / 2))
        let b = max(0, min(bottomRadius, rect.width / 2 - t, rect.height - t))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                          control: CGPoint(x: rect.minX + t, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        path.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
                          control: CGPoint(x: rect.minX + t, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
                          control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - t, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
