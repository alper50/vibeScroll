import SwiftUI
import VibeScrollCore

// MARK: - Session list

/// Every live session, one row each, with the quota line under them: the
/// notch's first page.
struct SessionListView: View {
    @ObservedObject private var controller = CardController.shared
    // The footer is computed from both probes' readings; watched here so a
    // new reading redraws it.
    @ObservedObject private var claudeUsage = UsageProbe.shared
    @ObservedObject private var antigravityUsage = AntigravityUsageProbe.shared
    @ObservedObject private var forker = SessionForker.shared
    @ObservedObject private var sharer = SessionSharer.shared
    /// The session whose name is being typed.
    @State private var renaming: String?
    /// Run after a row has handed its window forward — the notch folds itself
    /// away, since the thing asked for is now in front.
    var onFocus: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if controller.sessions.isEmpty, controller.pastSessions.isEmpty {
                Spacer()
                Text("No active agents")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                // One timeline drives every row's elapsed label, so the list
                // ticks with a single redraw a second instead of one per row.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(controller.sessions) { session in
                                row(for: session, now: context.date)
                            }
                            // No heading: the grey dot and the dimming say it.
                            ForEach(controller.pastSessions) { session in
                                row(for: session, now: context.date).opacity(0.8)
                            }
                        }
                    }
                }
            }

            let quotas = controller.quotaSummaries
            if !quotas.isEmpty {
                quotaFooter(quotas)
            }
        }
    }

    /// Quota under the list rather than on each row.
    ///
    /// One account, one allowance: four Claude sessions would otherwise each
    /// print the same 58% and read as a per-session figure, which is not a
    /// thing that exists. Absent entirely when the probe is off, which is the
    /// default — the list then looks exactly as it always has.
    ///
    /// With Claude's and Antigravity's readings both on screen, each is
    /// named, one after the other on the same line.
    @ViewBuilder
    private func quotaFooter(_ quotas: [QuotaSummary.Summary]) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(quotas.enumerated()), id: \.offset) { groupIndex, quota in
                if groupIndex > 0 {
                    Text(verbatim: "\u{00B7}").foregroundStyle(.quaternary).font(.system(size: 10))
                }
                if let owner = quota.attribution {
                    // Shown only when the list holds agents this reading does
                    // not cover, so one figure cannot look like it covers all.
                    Text(owner)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                ForEach(Array(quota.windows.enumerated()), id: \.offset) { index, window in
                    if index > 0 || quota.attribution != nil {
                        Text(verbatim: "\u{00B7}").foregroundStyle(.quaternary).font(.system(size: 10))
                    }
                    Text(window.label)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Text("\(window.percentUsed)%")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(color(for: window))
                }
            }

            Spacer(minLength: 4)

            if let untracked = quotas.first?.untrackedCount, untracked > 0 {
                // The other agents write no quota we can read. Said as a count
                // rather than left blank, so a missing figure reads as "not
                // measured" instead of "nothing spent".
                Text("\(untracked) untracked")
                    .font(.system(size: 10))
                    .foregroundStyle(.quaternary)
                    .fixedSize()
            }
        }
        .lineLimit(1)
        .frame(height: CardLayout.quotaFooterHeight, alignment: .leading)
    }

    /// Severity comes from the provider, so no threshold is invented here —
    /// except exhaustion, which is keyed off the percentage for the same reason
    /// it is everywhere else: it cannot drift when a label is renamed.
    private func color(for window: QuotaSummary.Window) -> Color {
        if window.isExhausted { return .red }
        switch window.severity {
        case .critical: return .red
        case .warning:  return .orange
        case .normal:   return .secondary
        case .unknown:  return .secondary
        }
    }

    private func row(for session: AgentSession, now: Date) -> some View {
        let clickable = SessionFocus.canFocus(session)
        return HStack(spacing: 6) {
            Circle()
                .fill(color(for: session.state))
                .frame(width: 6, height: 6)

            Text(TickerFormatter.agentLabel(for: session.agentKind))
                .font(.system(size: 11, weight: .medium))
                .fixedSize()

            if let name = session.projectName {
                Text(verbatim: "\u{00B7}").foregroundStyle(.quaternary).font(.system(size: 11))
                Text(verbatim: name)
                    .font(.system(size: 11))
                    // Steps back once the session has a name of its own.
                    .foregroundStyle(session.ownName == nil ? .secondary : .tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
            }

            sessionName(session)

            Spacer(minLength: 4)

            // Its subagents, counted. The row stays a working row while they
            // run, even after the session's own turn has ended.
            if let note = TickerFormatter.subagentNote(for: session) {
                HStack(spacing: 2) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9, weight: .semibold))
                    Text(verbatim: "\(session.activeSubagents)")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                }
                .foregroundStyle(Color.accentColor)
                .help(note)
                .fixedSize()
            }

            // Only Claude and Codex expose a readable transcript, so most rows
            // have no count at all. Shown only once there is something to show:
            // a fresh session reading "0" would look like a stalled one.
            if let tokens = session.tokens, tokens > 0 {
                Text(TickerFormatter.tokens(tokens))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                Text(verbatim: "\u{00B7}")
                    .font(.system(size: 10))
                    .foregroundStyle(.quaternary)
            }

            Text(TickerFormatter.elapsed(since: session.stateSince, now: now))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .fixedSize()

            if SessionForker.canFork(session) {
                HStack(spacing: 2) {
                    rowButton("arrow.branch", help: "Fork: carry on in a copy of this session",
                              busy: forker.inFlight.contains(session.id)) { forker.fork(session) }
                    rowButton("square.and.arrow.up", help: "Share: send this session to somebody",
                              busy: sharer.inFlight.contains(session.id)) { sharer.share(session) }
                }
            }
        }
        .frame(height: CardLayout.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture { if clickable { controller.focus(session); onFocus() } }
        .help(clickable ? "Open this session's window" : "")
    }

    /// The session's own name, after its folder. Clicking the name renames it;
    /// the rest of the row still opens the session.
    @ViewBuilder
    private func sessionName(_ session: AgentSession) -> some View {
        if renaming == session.id {
            SessionNameField(name: session.title ?? "") { typed in
                renaming = nil
                NotchWindowController.shared.endTextEntry()
                if let typed { AppDaemon.shared.rename(session, to: typed) }
            }
        } else if let name = session.ownName {
            SessionNameLabel(name: name, editable: SessionRenamer.canRename(session)) {
                NotchWindowController.shared.beginTextEntry()
                renaming = session.id
            }
        }
    }

    @ViewBuilder
    private func rowButton(_ symbol: String, help: LocalizedStringKey, busy: Bool,
                           action: @escaping () -> Void) -> some View {
        if busy {
            ProgressView().controlSize(.mini).frame(width: 16, height: 16)
        } else {
            RowButton(symbol: symbol, help: help, action: action)
        }
    }

    private func color(for state: AgentState) -> Color {
        switch state {
        case .working:    return .accentColor
        case .waiting:    return .orange
        case .done:       return .green
        case .registered: return .secondary
        case .idle:       return .gray.opacity(0.5)
        }
    }
}

/// A session's name. A pencil appears under the pointer where it can be
/// changed.
private struct SessionNameLabel: View {
    let name: String
    let editable: Bool
    let rename: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = HStack(spacing: 3) {
            Text(verbatim: name)
                .font(.system(size: 11))
                .foregroundStyle(hovering ? .primary : .secondary)
                .lineLimit(1)
                // The middle goes, not the end: "(fork 2)" is what tells a
                // copy from its original.
                .truncationMode(.middle)
            if hovering {
                Image(systemName: "pencil")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
        if editable {
            label
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .onTapGesture(perform: rename)
                .help("Rename this session")
        } else {
            label
        }
    }
}

/// Typing a session's name. Return keeps it, Escape does not.
private struct SessionNameField: View {
    @State var name: String
    /// The typed name, or `nil` if it was called off.
    let done: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Session name", text: $name)
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .focused($focused)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.12)))
            .onSubmit { done(name) }
            .onExitCommand { done(nil) }
            // A click in the field is not a click on the row.
            .onTapGesture { focused = true }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

private struct RowButton: View {
    let symbol: String
    let help: LocalizedStringKey
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(hovering ? Color.accentColor : Color.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: - Show list

/// The shows that have cards, with their counts. Picking one jumps to it.
///
/// Drawn on the notch's card page.
struct CategoryListView: View {
    @ObservedObject private var controller = CardController.shared

    var body: some View {
        let topics = controller.browsableCategories
        if topics.isEmpty {
            VStack {
                Spacer()
                Text("No cards yet")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(topics, id: \.category) { topic in
                        categoryRow(topic.category, count: topic.count)
                    }
                }
            }
        }
    }

    private func categoryRow(_ category: CardCategory, count: Int) -> some View {
        // The show the visible card came from, not whatever the agent is on:
        // this list sits in front of a card, and marking a different row would
        // be pointing at something the user cannot see.
        let isCurrent = controller.current?.category == category
        return Button { controller.showCategory(category) } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(isCurrent ? Color.accentColor : Color.clear)
                    .frame(width: 6, height: 6)

                Text(verbatim: category.label)
                    .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(verbatim: "\(count)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 4)
            .frame(height: CardLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Card body

/// A card, laid out: header, title, body, footer.
///
/// Plain inputs and no state of its own, so it can be drawn twice — once on
/// screen with the typewriter's partial text, and once off screen with the
/// finished text, to find out how tall the page has to be. One layout, used
/// for both, is what keeps the measurement honest: a second copy of these
/// fonts and paddings would drift the first time either was touched.
struct CardBodyView: View {
    let card: InfoCard
    let shown: TypewriterReveal.Revealed
    let context: [AgentSession]

    private var controller: CardController { CardController.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            Text(shown.title + caret(on: .title))
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(shown.body + caret(on: .body))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)

            // Zero at its minimum, so a measurement sees the text and nothing
            // else; on screen the page already fits, and this only absorbs
            // rounding.
            Spacer(minLength: 0)

            footer
        }
        .padding(14)
    }

    private var header: some View {
        HStack(spacing: 6) {
            // The badge was a label for as long as there was nothing else to
            // look at. It is the one piece of chrome already naming a topic, so
            // it is the obvious place to ask for a different one.
            Button { controller.showCategories() } label: {
                HStack(spacing: 3) {
                    Text(verbatim: card.category.label.uppercased())
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                        .opacity(0.7)
                }
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                .foregroundStyle(Color.accentColor)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Browse another show")

            Spacer()

            iconButton("xmark", help: "Dismiss card") { controller.dismissCard() }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let session = context.first {
                Text(contextLine(for: session))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else if let source = card.source {
                Text(source)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let link = card.link {
                Link(destination: link) {
                    Text("Read more").font(.system(size: 10, weight: .medium))
                }
            }

            // Hidden until the card has finished writing — offering "next"
            // mid-sentence invites skipping past text that hasn't arrived.
            // Held in the layout rather than removed from it, so the footer
            // doesn't jump at the moment the reveal completes.
            Button {
                controller.showNext()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("Next card")
            .opacity(shown.isComplete ? 1 : 0)
            .disabled(!shown.isComplete)
        }
    }

    private enum Field { case title, body }

    /// The caret follows the write head: it sits on the title until the first
    /// body character lands, then moves down with the text.
    private func caret(on field: Field) -> String {
        guard !shown.isComplete else { return "" }
        let caret = "\u{258D}"
        switch field {
        case .title: return shown.body.isEmpty ? caret : ""
        case .body:  return shown.body.isEmpty ? "" : caret
        }
    }

    /// "Claude · vibeScroll · Running git status" — enough to see why this card
    /// appeared without opening anything.
    private func contextLine(for session: AgentSession) -> String {
        var parts = [TickerFormatter.agentLabel(for: session.agentKind)]
        if let name = session.displayName { parts.append(name) }
        if let message = session.message, !message.isEmpty { parts.append(message) }
        return parts.joined(separator: " \u{00B7} ")
    }
}

// MARK: - Measuring

/// How tall a card's content is, found by laying `CardBodyView` out off
/// screen with the finished text.
///
/// Measured rather than estimated from character counts: the same 160
/// characters wrap to three lines or four depending on the words, the font and
/// the language, and a page sized from a guess is either clipped or half
/// empty. A hosting view per card is cheap next to what it replaces — this runs
/// once when a card arrives, not per frame.
@MainActor
enum CardMeasure {
    /// `width` is the width the card is laid out at: the notch island's.
    static func contentHeight(of card: InfoCard, context: [AgentSession],
                              width: Double) -> Double {
        let finished = TypewriterReveal.Revealed(title: card.title, body: card.body,
                                                 isComplete: true)
        let host = NSHostingView(rootView:
            CardBodyView(card: card, shown: finished, context: context)
                .frame(width: width))
        return Double(host.fittingSize.height)
    }
}

// MARK: - Shared

func iconButton(
    _ symbol: String, help: LocalizedStringKey, action: @escaping () -> Void
) -> some View {
    Button(action: action) {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.tertiary)
    }
    .buttonStyle(.plain)
    .help(help)
}
