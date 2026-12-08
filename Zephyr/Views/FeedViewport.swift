import SwiftUI

/// Where one row sits in the viewport — enough to put it back exactly.
/// Edges are fractions of the viewport's height from its top, so a row
/// taller than the viewport has one or both outside 0…1.
struct FeedRowPosition: Equatable {
    var id: Int
    /// The row's top edge.
    var top: CGFloat
    /// The row's bottom edge.
    var bottom: CGFloat
    /// The unit anchor that lands the row itself where it sits
    /// (`FeedViewport.unitAnchor`), clamped to 0…1: what the scroll
    /// binding is given before the first layout, when the row's height
    /// isn't known yet. In range — exact — for a row wholly in view and
    /// for one that covers the viewport; a coarse stand-in for one cut
    /// off by a single edge.
    var anchorY: CGFloat

    init(id: Int, frame: CGRect, viewportHeight height: CGFloat) {
        self.id = id
        top = frame.minY / height
        bottom = frame.maxY / height
        let exact = FeedViewport.unitAnchor(
            top: frame.minY, rowHeight: frame.height, viewportHeight: height)
        anchorY = min(max(exact ?? 0, 0), 1)
    }

    /// Where the row's top belongs in a viewport of `height`, at the
    /// height the row has now. The edge that was in view goes back to
    /// its fraction of the viewport — the bottom one for choice, as the
    /// feed reads upward from it; a row that covered the viewport (a
    /// post taller than the window, being read) goes back by its anchor.
    func wantedTop(rowHeight: CGFloat, viewportHeight height: CGFloat) -> CGFloat {
        if (0...1).contains(bottom) { return bottom * height - rowHeight }
        if (0...1).contains(top) { return top * height }
        return anchorY * (height - rowHeight)
    }

    /// Whether the row's live frame is back where it was parked.
    func isPlaced(_ frame: CGRect, viewportHeight height: CGFloat) -> Bool {
        abs(frame.minY - wantedTop(rowHeight: frame.height, viewportHeight: height)) < 2
    }
}

/// What the feed's viewport really shows, read from the live frames its
/// realized rows report (scroll-view coordinates: the viewport's top is
/// 0, its bottom the viewport height).
///
/// The scroll view's own geometry can't answer these questions: a lazy
/// stack's content size is an estimate — the realized rows' average
/// height times the row count — and one post taller than the window
/// throws it off by thousands of points. "At the bottom" by that estimate
/// can be a screenful short of the last message, or past it.
enum FeedViewport {
    /// The unit anchor that, scrolled to on a row, puts the row's top at
    /// `top`: a row anchored at y sits with its top at y × (viewport −
    /// row height). Exact whatever the row's height, and it need not lie
    /// in 0…1 — a post taller than the viewport is placed by anchors
    /// just outside it. Nil for a row exactly as tall as the viewport,
    /// which every anchor puts in the same place.
    static func unitAnchor(
        top: CGFloat, rowHeight: CGFloat, viewportHeight: CGFloat
    ) -> CGFloat? {
        let slack = viewportHeight - rowHeight
        guard abs(slack) >= 1 else { return nil }
        return top / slack
    }

    /// The row a warm reopen returns to: the bottom-most one whose bottom
    /// edge is on screen. Reading inside a post taller than the viewport
    /// leaves no such edge, so the post itself stands in — the row running
    /// past the viewport's bottom.
    static func readingPosition(rows: [Int: CGRect], height: CGFloat) -> FeedRowPosition? {
        guard height > 0 else { return nil }
        let edged = rows
            .filter { $0.value.maxY > 0 && $0.value.maxY <= height }
            .max { $0.value.maxY < $1.value.maxY }
        let found = edged ?? rows
            .filter { $0.value.minY < height && $0.value.maxY > height }
            .min { $0.value.minY < $1.value.minY }
        return found.map { FeedRowPosition(id: $0.key, frame: $0.value, viewportHeight: height) }
    }

    /// Whether the feed's end is in view, or within `slack` below it.
    /// Nil when the end sentinel isn't realized to say.
    static func endIsNear(_ end: CGRect?, height: CGFloat, slack: CGFloat = 60) -> Bool? {
        guard let end, height > 0 else { return nil }
        return end.maxY <= height + slack
    }

    /// The viewport runs past the feed's end: blank space under the last
    /// row. Never somewhere the reader scrolled to (short of an elastic
    /// overscroll, which springs back) — it is where a placement computed
    /// from estimated heights lands.
    static func isPastEnd(_ end: CGRect?, height: CGFloat) -> Bool {
        guard let end, height > 0 else { return false }
        return end.maxY < height - 2
    }

    /// The viewport rests on the feed's end, to the point.
    static func isAtEnd(_ end: CGRect?, height: CGFloat) -> Bool {
        guard let end, height > 0 else { return false }
        return end.maxY <= height + 1
    }
}

/// Where a parked feed's viewport sat when the user navigated away.
enum FeedScrollPosition {
    /// Sticky bottom: restore shows the newest messages, exactly as a
    /// live feed at the bottom would. `newestId` is the window's newest
    /// message at park time — a reopen compares it against the unreads
    /// to tell whether anything arrived while parked (and, if so, opens
    /// at the first arrival instead of the physical bottom).
    case bottom(newestId: Int?)
    /// Mid-history: a row on screen and where it sat — enough to
    /// reproduce the exact offset, independent of lazy-layout height
    /// estimates, including from inside a post taller than the viewport
    /// (`FeedViewport.readingPosition`).
    case row(FeedRowPosition)
}

/// A reference box the feed updates on every scroll tick (never observed
/// state — frames change per frame and must not re-render the feed),
/// parked in `FeedWarmCache` beside the model it describes.
@MainActor
final class FeedScrollMemory {
    var position: FeedScrollPosition?
}
