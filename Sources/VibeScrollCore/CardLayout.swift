import Foundation

/// Sizes for what the notch's pages draw: cards, moments and list rows.
///
/// Pure arithmetic rather than scattered between the window controller and
/// the views, so the page heights the island is sized from have tests.
public enum CardLayout {
    /// A card is as tall as its text, between these two.
    ///
    /// It used to be a fixed 200pt, sized for the longest text the line limits
    /// allow. The catalogue never comes close: measured across every card in
    /// both languages, the natural height runs from about 120pt to 170pt, so
    /// the fixed panel was on average a quarter empty — a gap under every card
    /// that read as something failing to load.
    ///
    /// The ceiling is the old fixed height, which the line limits (two title
    /// lines, five body lines) already guarantee is enough. The floor keeps a
    /// one-line card from shrinking into a strip that no longer reads as the
    /// same surface as its neighbours.
    public static let minCardHeight: Double = 120
    public static let maxCardHeight: Double = 200

    /// Page height for a card whose content measures `contentHeight`.
    ///
    /// Rounded up to a whole point so the last line is never shaved by a
    /// fraction, and a measurement that failed (zero, or not a number) falls
    /// back to the ceiling: a card too tall is a gap, a card too short is text
    /// cut off.
    public static func cardHeight(fitting contentHeight: Double) -> Double {
        guard contentHeight.isFinite, contentHeight > 0 else { return maxCardHeight }
        return min(max(contentHeight.rounded(.up), minCardHeight), maxCardHeight)
    }

    /// One session row.
    public static let rowHeight: Double = 28

    /// The header over a list page, and the gap under it.
    public static let listHeaderHeight: Double = 20
    public static let listSpacing: Double = 8

    /// The quota footer under the session list, when there is one to show.
    ///
    /// Carried in the page's size rather than allowed to overlap the list:
    /// without it the footer eats the last row, and a row half-hidden behind a
    /// summary looks like a rendering bug rather than a full list.
    public static let quotaFooterHeight: Double = 22

    /// A moment is two short lines and nothing else — no category strip, no
    /// footer, no "read more". Giving it the teaching card's height would leave
    /// most of the page empty and make a one-line remark look like an
    /// announcement.
    public static let momentHeight: Double = 92
}
