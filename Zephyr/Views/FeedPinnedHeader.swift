import SwiftUI

/// One run of rows under a conversation header.
struct FeedRun: Equatable {
    var firstRow: Int
    var lastRow: Int
    /// The height between the header and the run's first row: the NEW
    /// marker, when it sits there.
    var leadIn: CGFloat = 0
}

/// Which run's header floats at the top of the feed: the one under the
/// viewport's top edge whose own header has scrolled out above it. As the
/// run's last row leaves, it pushes the header out with it.
///
/// The feed draws this itself, over the scroll view, instead of leaving
/// it to `LazyVStack(pinnedViews:)`. Pinned headers and a scroll-position
/// binding don't mix. With a header pinned, the first re-render after any
/// scroll makes the stack rebuild its rows and the scroll view re-apply
/// the binding — and the binding has been rewritten, as the viewport
/// moved, to whichever child lies nearest its anchor. Inside a post
/// taller than the window that is no row at all: it is the pinned header
/// itself, whose place in the content is nowhere near where it is drawn.
/// So a feed at rest inside a tall post jumped — to that post's bottom
/// edge, to somewhere else in it, or to a blank — the moment anything
/// re-rendered it, which the end of every scroll does. Without pinned
/// views the stack never re-applies the binding at all.
@MainActor
@Observable
final class FeedPinnedHeader {
    /// The floating header's run, by its first row. Nil while that run's
    /// own header is in view (or the feed has no headers).
    private(set) var run: Int?
    /// How far the run's last row has pushed the header out the top
    /// (zero or negative).
    private(set) var offset: CGFloat = 0
    /// The header's height, as the floating one last measured.
    @ObservationIgnored var height: CGFloat = 35

    /// Reads the header's place from the rows' frames, after a layout
    /// pass. `runOf` gives the run a row belongs to (nil: no header).
    /// Observed state is written on edges only.
    func update(rows: [Int: CGRect], viewportHeight: CGFloat, runOf: (Int) -> FeedRun?) {
        // The row under the viewport's top edge.
        let top = rows
            .filter { $0.value.maxY > 0 && $0.value.minY < viewportHeight }
            .min { $0.value.minY < $1.value.minY }
        guard viewportHeight > 0, let top, let run = runOf(top.key) else {
            set(nil, 0)
            return
        }
        // The run's own header is still wholly in view above its first
        // row: nothing to float.
        if top.key == run.firstRow, top.value.minY - run.leadIn >= height {
            set(nil, 0)
            return
        }
        // The run's last row carries the header out with it.
        let push = rows[run.lastRow].map { min(0, $0.maxY - height) } ?? 0
        set(run.firstRow, push)
    }

    private func set(_ run: Int?, _ offset: CGFloat) {
        if self.run != run { self.run = run }
        if self.offset != offset { self.offset = offset }
    }
}

/// The floating header, drawn over the top of the scroll view. Its own
/// view, so only it — not the feed — re-evaluates as the header is
/// pushed out.
struct FeedFloatingHeader<Header: View>: View {
    let pinned: FeedPinnedHeader
    /// The header for a run, by its first row.
    @ViewBuilder let header: (Int) -> Header

    var body: some View {
        if let run = pinned.run {
            header(run)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    pinned.height = height
                }
                .offset(y: pinned.offset)
                // Pushed out, it leaves through the feed's top edge.
                .clipped()
        }
    }
}

/// A run's header in its place in the feed. Hidden while it is the one
/// floating: scrolled partway out, a sliver of it would show above the
/// floating copy.
struct FeedRunHeader<Header: View>: View {
    let pinned: FeedPinnedHeader
    let firstRow: Int
    @ViewBuilder let header: () -> Header

    var body: some View {
        header()
            .opacity(pinned.run == firstRow ? 0 : 1)
    }
}
