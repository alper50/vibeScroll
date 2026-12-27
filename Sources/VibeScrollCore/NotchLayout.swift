import Foundation

/// Geometry for the notch island — the one place vibeScroll draws.
///
/// The window is a fixed transparent box around the notch, sized for the
/// largest the island can grow to, and never resized — the island animates its
/// own shape inside it. Resizing a window per frame makes SwiftUI lay the whole
/// thing out again on every step, which is exactly the cost this app has spent
/// its life avoiding.
public enum NotchLayout {
    /// One side of the island: the session quota on the left, the agent doing
    /// the work on the right.
    public static let wing: Double = 56
    /// Keeps content off the flared top corners.
    public static let edgeInset: Double = 12

    /// Used when a notched screen reports no usable width.
    public static let fallbackNotchWidth: Double = 185
    public static let fallbackNotchHeight: Double = 32

    /// The closed island: the notch and both wings.
    public static func islandWidth(notchWidth: Double) -> Double {
        notchWidth + (wing + edgeInset) * 2
    }

    /// How far each side pushes out as the island opens. Mostly it grows
    /// downward; this little sideways give, on a spring that overshoots, is
    /// what makes opening read as a pop rather than a blind being lowered.
    public static let openOutset: Double = 14

    /// The open island.
    public static func openWidth(notchWidth: Double) -> Double {
        islandWidth(notchWidth: notchWidth) + openOutset * 2
    }

    public static let sidePadding: Double = 12

    /// Pages fill the open island. Cards are measured at this width for the
    /// notch.
    public static func contentWidth(notchWidth: Double) -> Double {
        openWidth(notchWidth: notchWidth) - sidePadding * 2
    }

    /// How far a side of the island is drawn in from the open width.
    ///
    /// Closed, every side sits `openOutset` in. A wing with nothing to show —
    /// no quota reading, no agent running — folds the rest of the way into
    /// the notch too: a strip of black beside the camera saying nothing just
    /// covers the menu bar. With both empty the island is only the notch.
    ///
    /// `growth` is how far the wing differs from `wing` to fit its content
    /// (see `wingGrowth`). Positive pushes the side out, past the open width
    /// when large — the result is negative then; negative draws it in to
    /// its content. Open, a side grown past the pop keeps that extra rather
    /// than drawing in under its own chips, and one drawn in opens fully.
    public static func wingInset(state: State, hasContent: Bool, growth: Double = 0) -> Double {
        guard hasContent else { return state == .collapsed ? openOutset + wing + edgeInset : 0 }
        switch state {
        case .collapsed: return openOutset - growth
        case .expanded: return min(0, openOutset - growth)
        }
    }

    /// The frame the island is drawn in: the open island with room either
    /// side for a wing to grow into. Either side, so the frame stays centred
    /// on the camera whichever wing grows.
    public static func frameWidth(notchWidth: Double) -> Double {
        openWidth(notchWidth: notchWidth) + maxAgentWingGrowth * 2
    }

    /// One agent's share of the live sessions.
    public struct AgentCount: Equatable, Sendable {
        public let kind: AgentKind
        /// Its sessions running or waiting.
        public let count: Int
        /// How many of those are waiting on you.
        public let waiting: Int
        /// Subagents running under its sessions — on its own chip, so two
        /// agents side by side never leave you guessing whose they are.
        public let subagents: Int

        public init(kind: AgentKind, count: Int, waiting: Int, subagents: Int = 0) {
            self.kind = kind
            self.count = count
            self.waiting = waiting
            self.subagents = subagents
        }
    }

    /// Who is doing the work, for the right wing.
    public struct AgentSummary: Equatable, Sendable {
        /// The agent with the most sessions running or waiting.
        public let leader: AgentKind
        /// Every running or waiting session, whichever agent.
        public let active: Int
        public let waiting: Int
        /// Subagents running under those sessions, all agents together. Not
        /// part of `active`: three subagents are still one session's work.
        public let subagents: Int
        /// Sessions per agent, most first — one chip each in the wing.
        public let breakdown: [AgentCount]
    }

    /// The agent most of the live sessions belong to — Cursor when it is
    /// mostly Cursor, Claude when it is mostly Claude.
    ///
    /// Only sessions running or waiting count; one that finished an hour ago
    /// is not who is working. A tie goes to whichever agent was heard from
    /// last, since that is the one that just did something.
    public static func agentSummary(for sessions: [AgentSession]) -> AgentSummary? {
        let live = sessions.filter { $0.state == .working || $0.state == .waiting }
        guard !live.isEmpty else { return nil }
        var counts: [AgentKind: Int] = [:]
        var waiting: [AgentKind: Int] = [:]
        var subagents: [AgentKind: Int] = [:]
        var latest: [AgentKind: Date] = [:]
        for session in live {
            counts[session.agentKind, default: 0] += 1
            subagents[session.agentKind, default: 0] += session.activeSubagents
            if session.state == .waiting { waiting[session.agentKind, default: 0] += 1 }
            latest[session.agentKind] = max(latest[session.agentKind] ?? .distantPast, session.updatedAt)
        }
        let ranked = counts.keys.sorted { a, b in
            if counts[a]! != counts[b]! { return counts[a]! > counts[b]! }
            if latest[a]! != latest[b]! { return latest[a]! > latest[b]! }
            return a.rawValue < b.rawValue
        }
        return AgentSummary(
            leader: ranked[0],
            active: live.count,
            waiting: live.filter { $0.state == .waiting }.count,
            subagents: live.reduce(0) { $0 + $1.activeSubagents },
            breakdown: ranked.map {
                AgentCount(kind: $0, count: counts[$0]!, waiting: waiting[$0] ?? 0,
                           subagents: subagents[$0] ?? 0)
            })
    }

    // MARK: - The agent wing

    /// What the right wing draws: a chip per agent, so a Claude session and
    /// an Antigravity one read as one of each rather than "2" under whichever
    /// icon spoke last.
    public struct AgentWing: Equatable, Sendable {
        public let chips: [AgentCount]
        /// Sessions belonging to agents too many to give a chip, shown as
        /// "+N". Zero almost always: it takes four different agents at once.
        public let overflow: Int
        /// Subagents under the agents folded into "+N", shown on that chip.
        public let overflowSubagents: Int

        public init(chips: [AgentCount], overflow: Int = 0, overflowSubagents: Int = 0) {
            self.chips = chips
            self.overflow = overflow
            self.overflowSubagents = overflowSubagents
        }
    }

    /// Up to this many agents get a chip each; past it, the first ones keep
    /// theirs and the rest fold into one "+N".
    public static let maxAgentChips = 3

    public static func agentWing(for summary: AgentSummary) -> AgentWing {
        let all = summary.breakdown
        guard all.count > maxAgentChips else { return AgentWing(chips: all) }
        let rest = all.dropFirst(maxAgentChips - 1)
        return AgentWing(chips: Array(all.prefix(maxAgentChips - 1)),
                         overflow: rest.reduce(0) { $0 + $1.count },
                         overflowSubagents: rest.reduce(0) { $0 + $1.subagents })
    }

    /// Sizes of the pieces in the agent wing. The view lays its chips out at
    /// exactly these widths, so the island can be grown to fit them before
    /// they are drawn rather than after.
    public enum AgentChip {
        public static let height: Double = 20
        public static let icon: Double = 14
        public static let leadingPad: Double = 3
        public static let gap: Double = 4
        public static let trailingPad: Double = 7
        /// One digit of the count at its font, monospaced.
        public static let digit: Double = 7
        /// Between chips.
        public static let spacing: Double = 4
        /// Inside a chip, between its count and its subagent count.
        public static let subagentSpacing: Double = 5
        public static let subagentGlyph: Double = 10
        public static let subagentDigit: Double = 6.5
        /// From the notch to the first chip, in either wing.
        public static let inset: Double = 4
        /// Black kept past the last piece once the wing has grown. The wing
        /// itself already ends 4pt past its slot (the edge inset less the
        /// island's flared corner), so the margin seen is this plus that.
        public static let trailingMargin: Double = 6

        static func digits(_ n: Int) -> Double { Double(String(max(0, n)).count) }

        public static func width(count: Int, subagents: Int = 0) -> Double {
            leadingPad + icon + gap + digit * digits(count) + subagentPart(subagents) + trailingPad
        }

        /// "+N", in a chip of its own.
        public static func overflowWidth(_ n: Int, subagents: Int = 0) -> Double {
            leadingPad + 4 + digit * (digits(n) + 1) + subagentPart(subagents) + trailingPad
        }

        public static func subagentWidth(_ n: Int) -> Double {
            subagentGlyph + 1 + subagentDigit * digits(n)
        }

        /// The subagent count with the space before it, or nothing.
        static func subagentPart(_ n: Int) -> Double {
            n > 0 ? subagentSpacing + subagentWidth(n) : 0
        }
    }

    /// The width the chips take, from the notch's edge outward.
    public static func agentWingWidth(_ wing: AgentWing) -> Double {
        var pieces = wing.chips.map { AgentChip.width(count: $0.count, subagents: $0.subagents) }
        if wing.overflow > 0 {
            pieces.append(AgentChip.overflowWidth(wing.overflow, subagents: wing.overflowSubagents))
        }
        return AgentChip.inset + pieces.reduce(0, +)
            + AgentChip.spacing * Double(max(0, pieces.count - 1))
    }

    /// The most a wing grows past `wing`. Bounded so the window, which is
    /// sized once, can hold it: enough for three agent chips that each carry
    /// a subagent count.
    public static let maxAgentWingGrowth: Double = 136

    /// How far a wing holding `contentWidth` (measured from the notch's
    /// edge) differs from `wing`: positive pushes the side out, negative
    /// draws it in. Either way the black ends `AgentChip.trailingMargin`
    /// past the content — a fixed slot left a ring or a single chip sitting
    /// in a strip of black wider than itself.
    public static func wingGrowth(contentWidth: Double) -> Double {
        let needed = contentWidth + AgentChip.trailingMargin - wing
        return min(maxAgentWingGrowth, max(-wing, needed))
    }

    /// How far the right wing grows, or draws in, to fit its chips.
    public static func agentWingGrowth(_ wing: AgentWing?) -> Double {
        guard let wing else { return 0 }
        return wingGrowth(contentWidth: agentWingWidth(wing))
    }

    // MARK: - The quota wing

    /// One provider's quota in the left wing: whose it is, and the window
    /// the closed island shows for it.
    public struct QuotaBadge: Equatable, Sendable {
        /// The agent whose icon the ring goes round.
        public let kind: AgentKind
        public let window: QuotaWindow

        public init(kind: AgentKind, window: QuotaWindow) {
            self.kind = kind
            self.window = window
        }
    }

    /// A badge per provider with a reading, in the order given — for the
    /// agents in `live` only. Each quota chip pairs with that agent's chip in
    /// the right wing: Antigravity's quota is not shown while only Claude is
    /// working, and with nothing running there is no quota beside the
    /// camera. The session list's footer follows the same rule.
    public static func quotaBadges(for snapshots: [QuotaSnapshot], live: AgentSummary?) -> [QuotaBadge] {
        let liveKinds = Set(live?.breakdown.map(\.kind) ?? [])
        return snapshots.compactMap { snapshot in
            guard let window = quotaWindow(in: snapshot),
                  let kind = QuotaSummary.coveredKinds(provider: snapshot.provider).first,
                  liveKinds.contains(kind)
            else { return nil }
            return QuotaBadge(kind: kind, window: window)
        }
    }

    /// Sizes of a quota chip: the agent's icon inside a ring showing how much
    /// is used, then the percentage. The same capsule as an agent chip, so
    /// the two wings read as one design — and the icon says, without a word,
    /// whose quota the number is.
    public enum QuotaChip {
        public static let ring: Double = 18
        public static let ringLine: Double = 2
        public static let icon: Double = 12
        public static let leadingPad: Double = 1
        public static let gap: Double = 3
        /// The "%" after the digits, at its smaller font.
        public static let percentSign: Double = 6.5

        public static func width(percent: Int) -> Double {
            leadingPad + ring + gap + AgentChip.digit * AgentChip.digits(percent)
                + percentSign + AgentChip.trailingPad
        }
    }

    /// The width the quota chips take, from the notch's edge outward.
    public static func quotaWingWidth(_ badges: [QuotaBadge]) -> Double {
        guard !badges.isEmpty else { return 0 }
        return AgentChip.inset
            + badges.map { QuotaChip.width(percent: $0.window.percentUsed) }.reduce(0, +)
            + AgentChip.spacing * Double(badges.count - 1)
    }

    /// How far the left wing grows, or draws in, to fit its chips.
    public static func quotaWingGrowth(_ badges: [QuotaBadge]) -> Double {
        badges.isEmpty ? 0 : wingGrowth(contentWidth: quotaWingWidth(badges))
    }

    /// The quota the closed island shows: the rolling session window — the
    /// one that runs out in an afternoon — or, from a provider that reports
    /// no such window, whichever is closest to its limit.
    public static func quotaWindow(in snapshot: QuotaSnapshot?) -> QuotaWindow? {
        guard let snapshot else { return nil }
        return snapshot.windows.first { QuotaPace.sessionKinds.contains($0.kind) }
            ?? snapshot.tightest
    }

    /// The page switcher at the top of the open island.
    public static let tabBarHeight: Double = 30
    public static let bottomPadding: Double = 8

    /// A page is as tall as what is on it, between these two.
    /// A page with nothing on it but a line saying so.
    public static let minPageHeight: Double = 72
    /// The least any page is: a list of one row, which needs no more.
    public static let singleRowPageHeight: Double = CardLayout.rowHeight + 8
    public static let maxPageHeight: Double = 400

    /// Height below the notch when open, for a page whose content wants
    /// `pageHeight`.
    public static func dropHeight(pageHeight: Double) -> Double {
        tabBarHeight + clampedPageHeight(pageHeight) + bottomPadding
    }

    public static func clampedPageHeight(_ pageHeight: Double) -> Double {
        let page = pageHeight.isFinite ? pageHeight : maxPageHeight
        return min(max(page.rounded(.up), singleRowPageHeight), maxPageHeight)
    }

    /// Room around the island inside its window.
    public static let windowMargin: Double = 24

    /// The fixed window: wide enough for the open island, tall enough for
    /// the tallest page.
    public static func windowSize(notchWidth: Double, notchHeight: Double) -> CGSize {
        CGSize(width: frameWidth(notchWidth: notchWidth) + windowMargin * 2,
               height: notchHeight + dropHeight(pageHeight: maxPageHeight) + windowMargin)
    }

    /// What the open island shows, in the order its tabs read.
    public enum Page: Int, CaseIterable, Sendable {
        case sessions, card, tasks

        /// The page a swipe lands on, or `nil` at either end.
        public func neighbour(forward: Bool) -> Page? {
            Page(rawValue: rawValue + (forward ? 1 : -1))
        }
    }

    /// Where opening lands.
    ///
    /// Hovering is a glance at what the agents are doing, so it always opens
    /// on the sessions — a card waiting there keeps its dot on the card tab.
    /// A click lands on the card if one is waiting to be read — that is the
    /// likely reason for it — otherwise wherever they left it.
    public static func openingPage(hasUnreadCard: Bool, last: Page, hovered: Bool = false) -> Page {
        if hovered { return .sessions }
        return hasUnreadCard ? .card : last
    }

    public enum State: Equatable, Sendable {
        case collapsed
        /// Open, by hovering or by a click.
        case expanded
    }
}

/// Whether the card waiting in the notch has been seen.
///
/// The notch never unfolds on its own — a card arriving marks itself here and
/// a dot appears on the closed island, and that is all. It is read when somebody opens the card
/// page, or when the card goes away.
public struct NotchInbox: Equatable, Sendable {
    public private(set) var unreadCardID: String?

    public init(unreadCardID: String? = nil) {
        self.unreadCardID = unreadCardID
    }

    public var hasUnread: Bool { unreadCardID != nil }

    /// A card reached the notch. Nothing is unread if it arrived in front of
    /// somebody already looking at the card page — Next, a picked show — or
    /// because they asked for it.
    public mutating func arrived(cardID: String, alreadyVisible: Bool) {
        unreadCardID = alreadyVisible ? nil : cardID
    }

    /// The card page was opened.
    public mutating func viewed() { unreadCardID = nil }

    /// The card left before anyone read it: dismissed, or the cards turned off.
    /// A badge for a card that is no longer there points at nothing.
    public mutating func cardChanged(to currentID: String?) {
        guard let unread = unreadCardID, unread != currentID else { return }
        unreadCardID = nil
    }
}
