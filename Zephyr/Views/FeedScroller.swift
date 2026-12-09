import SwiftUI

/// The feed's scroll position has one owner.
///
/// Every programmatic move — an open, following an arrival, a warm
/// restore, a link, a selection reveal, a rescue — is a *placement*: a
/// target that is asserted and then checked against the rows' live frames
/// until it is where it belongs. There is one at a time: a new placement
/// replaces the one in flight, and the reader taking the scroll ends it on
/// the spot. Nothing here waits a fixed delay and hopes layout has
/// settled; a placement is finished when the frames say so.
///
/// Why it has to check: the scroll view lands by a lazy stack's estimated
/// heights (`FeedViewport`), so a first move can stop short of its
/// target, past the feed's end, or in space that realizes no rows at all.
///
/// The view draws from three things here — the position binding, whether
/// the viewport is at the feed's end, and whether hit testing is paused —
/// and nothing else is observed: frames change every scroll tick and must
/// not re-render the feed.
@MainActor
@Observable
final class FeedScroller {
    // MARK: Scroll ids

    /// The sentinel at the very end of the stack — below the last
    /// message, outbox rows and typing indicator — so "the end" really is
    /// the end. Applied by the feed as the sentinel's outermost modifier.
    nonisolated static let endId = "feed-bottom"
    nonisolated static let markerId = "unread-marker"
    nonisolated static func rowId(_ row: Int) -> String { "msg-\(row)" }

    /// An unread marker (or a linked message) opens in the upper quarter,
    /// with what follows it below.
    static let quarter = UnitPoint(x: 0.5, y: 0.25)

    /// Clearance under the pinned section header: a row whose top is
    /// inside it counts as covered, not visible.
    static let headerClearance: CGFloat = 28

    /// Where a placement puts the viewport.
    enum Target: Equatable {
        /// The feed's end at the viewport's bottom: where arrivals are
        /// followed from.
        case end
        /// The NEW marker, above `row`, in the upper quarter.
        case marker(row: Int)
        /// A linked (or notified) message, its top on the quarter line.
        case message(Int)
        /// A row back exactly where it was parked.
        case parked(FeedRowPosition)
        /// The selected row brought into view, at the end it was reached
        /// from.
        case reveal(row: Int, movingUp: Bool)

        var row: Int? {
            switch self {
            case .end: nil
            case .marker(let row), .message(let row), .reveal(let row, _): row
            case .parked(let position): position.id
            }
        }
    }

    /// What the scroller is doing. Derived, not stored: a placement in
    /// flight, else whatever the frames show.
    enum Mode: Equatable {
        /// At the feed's end: arrivals keep the viewport there.
        case following
        /// Anywhere else: nothing automatic moves the viewport.
        case reading
        case placing(Target)
    }

    var mode: Mode {
        if let flight { return .placing(flight.target) }
        return nearBottom ? .following : .reading
    }

    // MARK: Drawn state

    /// The scroll-position binding. Two-way: the scroll view rewrites it
    /// to whichever child sits at `anchorPlacement` as the viewport moves,
    /// and holds that child there while content around it changes — which
    /// is what keeps the viewport still as history prepends.
    var anchorId: String?
    private(set) var anchorPlacement: UnitPoint
    /// The feed's end is in view, or within reach: arrivals are followed
    /// and read, and the jump-to-latest control hides.
    private(set) var nearBottom: Bool
    /// Content hit response is paused while the feed scrolls: rows
    /// crossing a stationary cursor otherwise flip their hover state — a
    /// full row re-render per crossing, which stutters heavy transcripts.
    /// Restored shortly after the scroll settles.
    private(set) var pausesHitTesting = false

    // MARK: The viewport, as its rows report it

    /// Live row frames in scroll-view coordinates. Read after a layout
    /// pass, not during one (`afterLayout`).
    @ObservationIgnored private(set) var rows: [Int: CGRect] = [:]
    /// When each frame was reported, in report order: the newer of two
    /// that can't both be true is the true one (`dropStaleFrames`).
    @ObservationIgnored private var rowStamps: [Int: Int] = [:]
    /// The content offset as of the layout pass each row last reported in.
    @ObservationIgnored private var rowOffsets: [Int: CGFloat] = [:]
    @ObservationIgnored private var settledStamp = 0
    @ObservationIgnored private var endStamp = 0
    @ObservationIgnored private var stamp = 0
    @ObservationIgnored private var framesChanged = false
    @ObservationIgnored private var afterLayoutPending = false
    @ObservationIgnored private(set) var viewportHeight: CGFloat = 0
    @ObservationIgnored private var contentOffset: CGFloat = 0
    /// The scroll view's own verdict that it rests on its very bottom:
    /// as far down as scrolling goes. That can stop short of the feed's
    /// real end (an estimate again) — but the reader can get no lower
    /// either, so it counts as the end, and the next placement there
    /// reaches the real one.
    @ObservationIgnored private var restsOnBottom = false
    @ObservationIgnored private var geometryNearBottom = false
    /// The end sentinel's frame while it is realized.
    @ObservationIgnored private var end: CGRect?
    @ObservationIgnored private var endEverReported = false
    /// Viewport moves seen while scrolling, and the count at the
    /// sentinel's last report. A realized row reports on every one, so a
    /// sentinel gone quiet while the viewport kept moving was recycled
    /// without its disappear — its frame is stale.
    @ObservationIgnored private var scrollTick = 0
    @ObservationIgnored private var endTick = 0
    @ObservationIgnored private var phaseScrolling = false
    @ObservationIgnored private var animating = false
    @ObservationIgnored private var userScrolling = false
    /// The reader has scrolled this feed themselves since it opened.
    @ObservationIgnored private(set) var readerHasScrolled = false
    @ObservationIgnored private(set) var proxy: ScrollViewProxy?

    /// The sentinel's frame, when it can be believed. Not when it claims
    /// to be on screen while no message row is: a layout that moved the
    /// rows away can leave its last report behind.
    private var liveEnd: CGRect? {
        guard let end, scrollTick - endTick <= 2 else { return nil }
        if end.maxY > 0, end.minY < viewportHeight, !rowsOnScreen { return nil }
        return end
    }

    // MARK: The feed behind it

    /// What the feed opened on. The binding starts there (init), so the
    /// first layout lands on it; the opening placement then holds it
    /// through the window's own opening layout.
    let opening: Target
    @ObservationIgnored private let memory: FeedScrollMemory?
    @ObservationIgnored private let newestRow: () -> Int?
    @ObservationIgnored private let hasRow: (Int) -> Bool
    @ObservationIgnored private let hasMarker: () -> Bool
    /// Placement diagnostics, when someone is listening.
    @ObservationIgnored var trace: ((String) -> Void)?
    /// Called after each layout pass, once the frames are read: for what
    /// else follows the rows (the floating conversation header).
    @ObservationIgnored var onLayout: (() -> Void)?

    // MARK: The placement in flight

    private struct Flight {
        let target: Target
        let animated: Bool
        /// An open: checked for its whole life, not just until it first
        /// lands — the window's opening layout moves the viewport under
        /// it a pass late.
        let holds: Bool
        let began: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
        let abandon: (() -> Bool)?
        var lastAssert: ContinuousClock.Instant
        var asserts = 0
        var promptAsserts = 0
        /// The approach to an unrealized target: whether the binding's
        /// jump has been tried, the realized row last stepped from, and
        /// whether the binding is away, owing the jump back.
        var jumped = false
        var steppedFrom: Int?
        var away = false
        /// The exact move owed once a binding move has landed
        /// (`scrollRow`).
        var exactNext: (row: Int, top: CGFloat, animation: Animation?)?
    }

    @ObservationIgnored private var flight: Flight?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var assertPending = false
    @ObservationIgnored private var didOpen = false
    /// The scroll view is on screen. Off it, its rows vanish one by one
    /// and nothing they stop reporting is news about the viewport.
    @ObservationIgnored private var attached = false
    /// The feed has shown rows at rest since it opened: there is
    /// somewhere to go back to. Until then, the open is still owed.
    @ObservationIgnored private var landed = false
    @ObservationIgnored private var restCheck: Task<Void, Never>?
    /// Rescues in a row that didn't take: past a few, stop trying.
    @ObservationIgnored private var rescues = 0
    @ObservationIgnored private var hitTestRestore: Task<Void, Never>?
    @ObservationIgnored private let clock = ContinuousClock()

    /// - Parameters:
    ///   - markerItemExists: whether the NEW marker is in the content yet
    ///     (a warm reopen aims at arrivals whose marker is placed on
    ///     appear; the binding starts on their row instead).
    ///   - newestRow: the feed's newest message, for the parked position.
    ///   - hasRow: whether a message is still in the feed's window.
    ///   - hasMarker: whether the NEW marker is in the content now.
    init(
        opening: Target, markerItemExists: Bool = true,
        memory: FeedScrollMemory? = nil,
        newestRow: @escaping () -> Int? = { nil },
        hasRow: @escaping (Int) -> Bool = { _ in true },
        hasMarker: @escaping () -> Bool = { true }
    ) {
        self.opening = opening
        self.memory = memory
        self.newestRow = newestRow
        self.hasRow = hasRow
        self.hasMarker = hasMarker
        // The target must be the binding's value BEFORE the first layout
        // pass: re-aiming after it re-targets the lazy stack
        // mid-estimation, which could park the viewport in unrealized
        // space.
        let (id, placement) = Self.coarseAnchor(
            for: opening, newest: newestRow(), markerItemExists: markerItemExists)
        anchorId = id
        anchorPlacement = placement
        // As the open will find it: starting `true` for a mid-history open
        // flipped on the first geometry pass, re-rendering the feed inside
        // the frame its scroll observers were reporting.
        nearBottom = opening == .end
    }

    /// What the binding takes for a target before its row's height is
    /// known: the coarse move. The exact one follows through the proxy,
    /// once the row is realized (`scrollRow`).
    ///
    /// The end is reached by way of the newest message, not its own
    /// sentinel: bound to the sentinel, a first layout whose viewport
    /// takes in the tail of a post taller than the window lands in space
    /// that realizes nothing — a blank feed — where the same layout bound
    /// to the row above it comes out right. The sentinel is a step
    /// further, once that row is on screen.
    private static func coarseAnchor(
        for target: Target, newest: Int?, markerItemExists: Bool = true
    ) -> (String, UnitPoint) {
        switch target {
        case .end: (newest.map(rowId) ?? endId, .bottom)
        case .marker(let row): (markerItemExists ? markerId : rowId(row), quarter)
        case .message(let row): (rowId(row), quarter)
        case .parked(let position): (rowId(position.id), UnitPoint(x: 0, y: position.anchorY))
        // Bottom-anchored, so the row lands fully visible and realized.
        case .reveal(let row, _): (rowId(row), .bottom)
        }
    }

    // MARK: - What the feed asks for

    /// Puts the viewport on `target`, checked until it is there (up to a
    /// second), unless the reader scrolls first.
    func place(_ target: Target, animated: Bool = false) {
        begin(target, animated: animated)
    }

    /// A message arrived at the feed's end: stay with it — but only from
    /// the end. A reader anywhere else is left where they are.
    func followArrival() {
        if nearBottom { begin(.end) }
    }

    /// Scrolls the newly selected message into place, unless it already
    /// sits acceptably. `wanted` says the selection is still on it; the
    /// reveal is dropped when it moves on.
    func reveal(
        _ row: Int, movingUp: Bool, fromPointer: Bool, while wanted: @escaping () -> Bool
    ) {
        guard !revealPlaced(row, fromPointer: fromPointer) else {
            trace?("reveal \(row): already placed")
            return
        }
        // Longer than most: a row far off is walked to.
        begin(
            .reveal(row: row, movingUp: movingUp), animated: true,
            lasting: .seconds(1.5), abandon: { !wanted() })
    }

    // MARK: - What the scroll view reports

    /// The scroll view is on screen. The first time, the open begins its
    /// hold; a later re-appear (a sheet dismissing) must not pull the
    /// viewport back to it.
    func attach(_ proxy: ScrollViewProxy) {
        self.proxy = proxy
        attached = true
        guard !didOpen else { return }
        didOpen = true
        // The binding's initial value was the first assertion; the hold
        // only steps in if the frames show it didn't take.
        begin(opening, holds: true, lasting: .seconds(1.5), assertNow: false)
    }

    /// The scroll view left the screen: the placement in flight goes with
    /// it, and the parked position stays as it was last read.
    func detach() {
        attached = false
        if flight != nil { finish("detached") }
        restCheck?.cancel()
    }

    func rowFrameChanged(_ row: Int, _ frame: CGRect) {
        stamp &+= 1
        rows[row] = frame
        rowStamps[row] = stamp
        framesChanged = true
        viewportChanged()
    }

    /// A row left the stack — as far as that can be trusted. A row whose
    /// last frame has it on screen, with the viewport where it was when
    /// the row reported, didn't scroll away: the stack is rebuilding it
    /// in place (a re-render can do that), and it will report again, or
    /// not move at all. Forgetting it read as a viewport with no rows in
    /// it.
    func rowDisappeared(_ row: Int) {
        if let frame = rows[row], frame.maxY > 0, frame.minY < viewportHeight,
           let offset = rowOffsets[row], abs(offset - contentOffset) < 0.5 {
            return
        }
        forget(row)
        viewportChanged()
    }

    private func forget(_ row: Int) {
        rows[row] = nil
        rowStamps[row] = nil
        rowOffsets[row] = nil
    }

    func endFrameChanged(_ frame: CGRect) {
        stamp &+= 1
        end = frame
        endStamp = stamp
        endTick = scrollTick
        endEverReported = true
        framesChanged = true
        viewportChanged()
    }

    func endDisappeared() {
        end = nil
        viewportChanged()
    }

    /// Something about the viewport was reported. Reports arrive one row
    /// at a time through a layout pass, and a reading taken halfway sees
    /// half the rows where they were: so the reading waits for the turn
    /// after, once per pass.
    private func viewportChanged() {
        guard !afterLayoutPending else { return }
        afterLayoutPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            afterLayoutPending = false
            afterLayout()
        }
    }

    private func afterLayout() {
        guard attached else { return }
        dropStaleFrames()
        for (row, stamp) in rowStamps where stamp > settledStamp {
            rowOffsets[row] = contentOffset
        }
        settledStamp = stamp
        refresh()
        onLayout?()
        holdCheck()
        checkAtRest()
    }

    /// A row recycled without its disappear leaves its last frame behind
    /// — an open does this to the rows its first layout pass realized
    /// before it jumped to its target — and a stale frame claiming to be
    /// on screen reads as rows that aren't there, or an end that isn't.
    /// Rows run down the feed in id order with the end after them, so two
    /// frames out of that order can't both be true: the newer report
    /// stands.
    private func dropStaleFrames() {
        guard framesChanged else { return }
        framesChanged = false
        // (id, frame, stamp); the end sorts after every row.
        var entries = rows.map { (id: $0.key, frame: $0.value, stamp: rowStamps[$0.key] ?? 0) }
        if let end { entries.append((id: Int.max, frame: end, stamp: endStamp)) }
        guard entries.count > 1 else { return }
        entries.sort { $0.stamp > $1.stamp }
        var kept: [(id: Int, frame: CGRect)] = []
        for entry in entries {
            let conflicts = kept.contains { other in
                entry.id < other.id
                    ? entry.frame.maxY > other.frame.minY + 1
                    : other.frame.maxY > entry.frame.minY + 1
            }
            if !conflicts {
                kept.append((entry.id, entry.frame))
            } else if entry.id == Int.max {
                end = nil
            } else {
                forget(entry.id)
            }
        }
    }

    func phaseChanged(_ phase: ScrollPhase) {
        // User-driven phases only — programmatic scrolls (the binding,
        // placement passes) report `.animating`.
        switch phase {
        case .tracking, .interacting, .decelerating:
            readerHasScrolled = true
            if !userScrolling {
                userScrolling = true
                // The reader has the scroll: whatever was being placed
                // is theirs to overrule. A pass still re-asserting
                // pulled the feed back out from under them.
                if flight != nil { finish("reader took the scroll") }
            }
        default:
            userScrolling = false
        }
        phaseScrolling = phase.isScrolling
        animating = phase == .animating
        hitTestRestore?.cancel()
        if phase.isScrolling {
            // Same-value writes still invalidate; write only edges.
            if !pausesHitTesting { pausesHitTesting = true }
        } else {
            // Debounced restore: a physical scroll wheel bounces through
            // idle between ticks — re-enabling per tick would thrash
            // hover (and re-render the feed) mid-scroll.
            hitTestRestore = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                self?.pausesHitTesting = false
            }
            // Come to rest: an elastic overscroll has sprung back by now,
            // so a viewport still past the end is stuck there.
            viewportChanged()
        }
    }

    /// The scroll view's geometry, reduced to what is used. `offset`
    /// changes on every scroll tick, so the observer runs on every one —
    /// with only the flags in it, it ran as they flipped, and "at the
    /// bottom" froze at whatever it was a few points off the bottom.
    struct Geometry: Equatable {
        var offset: CGFloat = 0
        var containerHeight: CGFloat = 0
        /// The (estimated) content height: with it, the observer also
        /// runs when the content changes under a still viewport.
        var contentHeight: CGFloat = 0
        /// Within 60pt of the bottom, by the scroll view's own (estimated)
        /// content size. Used only until the end sentinel reports.
        var nearBottom = false
        /// Off the very bottom at all.
        var offBottom = false

        init() {}

        init(_ geometry: ScrollGeometry) {
            let bottomGap = geometry.contentSize.height - geometry.visibleRect.maxY
            offset = geometry.contentOffset.y
            containerHeight = geometry.containerSize.height
            contentHeight = geometry.contentSize.height
            nearBottom = bottomGap < 60
            offBottom = bottomGap > 2
        }
    }

    func geometryChanged(from old: Geometry, to new: Geometry) {
        viewportHeight = new.containerHeight
        contentOffset = new.offset
        restsOnBottom = !new.offBottom
        geometryNearBottom = new.nearBottom
        if phaseScrolling, old.offset != new.offset {
            scrollTick &+= 1
        }
        viewportChanged()
        // The window's opening layout resizing the viewport (100 is its
        // size before the first real layout) moves an open with it: the
        // toolbar takes its full height a pass after the feed's first
        // placement. Put it back on the next turn — before the window is
        // on screen — rather than leaving it to the poll, whose
        // correction was a visible jump just after the window opened.
        if flight?.holds == true,
           old.containerHeight > 100, old.containerHeight != new.containerHeight {
            assertSoon(evenIfPlaced: true)
        }
    }

    // MARK: - Where the viewport stands

    /// Reads the viewport from the rows' live frames, after each layout
    /// pass: whether it shows the end, and the position a warm reopen
    /// returns to. Observed state is written on edges only.
    private func refresh() {
        let height = viewportHeight
        // Before the first geometry pass there is nothing to read.
        guard height > 0 else { return }
        // The sentinel is realized wherever the end is in reach, so once
        // it has reported, silence means "not near". Before that, the
        // scroll view's own distance is all there is.
        let endNear = FeedViewport.endIsNear(liveEnd, height: height)
            ?? (endEverReported ? false : geometryNearBottom)
        // A placement on its way to the end counts as there: the open's
        // layout drifts it and the hold puts it back, and the flip in
        // between flashed the jump-to-latest control into the window.
        let headingToEnd = flight?.target == .end
        let near = endNear || restsOnBottom || headingToEnd
        if nearBottom != near { nearBottom = near }
        if rowsOnScreen { rescues = 0 }
        // Park the viewport for a warm reopen: at the end the restore
        // sticks to the end; anywhere else it's a row and where it sits.
        // Continuous (a reference box, no invalidation) — teardown order
        // makes a one-shot onDisappear read unreliable. Not mid-placement:
        // where a move is passing through is nowhere to come back to.
        guard flight == nil else { return }
        // Only from a viewport that shows rows: there is no coming back to
        // anything else.
        guard attached, rowsOnScreen else { return }
        landed = true
        guard let memory else { return }
        if near {
            memory.position = .bottom(newestId: newestRow())
        } else if let row = FeedViewport.readingPosition(rows: rows, height: height) {
            memory.position = .row(row)
        }
    }

    /// The feed's end is at (or above) the viewport's bottom with `row`
    /// no higher than the quarter line it was aimed at: nothing below it
    /// can fill the rest. Asking for the quarter line anyway is what
    /// parked the viewport past the end, blank — the row belongs as high
    /// as the end lets it go.
    private func endLimits(_ row: Int) -> Bool {
        guard let end = liveEnd, let frame = rows[row] else { return false }
        let overshoot = viewportHeight - end.maxY
        guard overshoot >= -1 else { return false }
        return frame.minY + max(overshoot, 0) >= viewportHeight * 0.25 - 4
    }

    /// The row is on screen with the feed's start at the viewport's top:
    /// it can't be brought any lower.
    private func startLimits(_ row: Int) -> Bool {
        guard contentOffset <= 1, let frame = rows[row] else { return false }
        return frame.minY >= 0 && frame.minY < viewportHeight * 0.25
    }

    /// Some message row is in the viewport. None, with a feed that has
    /// messages, is the blank the lazy stack leaves when a move lands in
    /// space it had only estimated.
    private var rowsOnScreen: Bool {
        rows.values.contains { $0.maxY > 0 && $0.minY < viewportHeight }
    }

    private func isPlaced(_ target: Target) -> Bool {
        let height = viewportHeight
        guard height > 0 else { return false }
        switch target {
        case .end:
            guard let end = liveEnd else { return false }
            return FeedViewport.isAtEnd(end, height: height)
                && !FeedViewport.isPastEnd(end, height: height)
        case .marker(let row):
            // No marker in the content (the server's answer cleared it
            // mid-open): its row stands in.
            guard hasMarker() else { return isPlaced(.message(row)) }
            if endLimits(row) { return isPlaced(.end) }
            if startLimits(row) { return true }
            guard let frame = rows[row] else { return false }
            // The marker sits on the line; its row starts just under it.
            return frame.minY >= height * 0.25 - 4 && frame.minY <= height * 0.25 + 60
        case .message(let row):
            if endLimits(row) { return isPlaced(.end) }
            if startLimits(row) { return true }
            guard let frame = rows[row] else { return false }
            return abs(frame.minY - height * 0.25) < 3
        case .parked(let position):
            guard let frame = rows[position.id] else { return false }
            return position.isPlaced(frame, viewportHeight: height)
        case .reveal(let row, let movingUp):
            return revealSettled(row, movingUp: movingUp)
        }
    }

    // MARK: - The placement engine

    private func begin(
        _ target: Target, animated: Bool = false, holds: Bool = false,
        lasting: Duration = .seconds(1), assertNow: Bool = true,
        abandon: (() -> Bool)? = nil
    ) {
        generation &+= 1
        let now = clock.now
        flight = Flight(
            target: target, animated: animated, holds: holds,
            began: now, deadline: now + lasting, abandon: abandon,
            // An open's first check waits out the first layout.
            lastAssert: assertNow ? now : now + .milliseconds(150))
        trace?("place \(target)")
        if assertNow { assert(mayDetour: true) }
        refresh()
        let generation = generation
        Task { @MainActor [weak self] in
            await self?.fly(generation)
        }
    }

    /// Polls per frame (geometry lands at most once per frame) until the
    /// target is placed, the placement is dropped, or its time is up —
    /// re-asserting sparingly, so a scroll animation in flight gets room
    /// to run.
    private func fly(_ generation: Int) async {
        while self.generation == generation, let deadline = flight?.deadline,
              clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
            guard self.generation == generation, let flight else { return }
            dropStaleFrames()
            if flight.abandon?() == true {
                finish("dropped")
                return
            }
            if let exact = flight.exactNext {
                // The binding's move has to be laid out before the exact
                // one can stand on it.
                guard clock.now - flight.lastAssert >= .milliseconds(40) else { continue }
                self.flight?.exactNext = nil
                self.flight?.lastAssert = clock.now
                scrollRow(exact.row, top: exact.top, animation: exact.animation, bindFirst: false)
                continue
            }
            if isPlaced(flight.target) {
                // Not before a layout pass has had the chance to say
                // otherwise: frames from before the change that prompted
                // the placement would pass it on the spot.
                if flight.holds || clock.now - flight.began < .milliseconds(50) { continue }
                finish("placed")
                return
            }
            let sinceAssert = clock.now - flight.lastAssert
            if animating, sinceAssert < .milliseconds(400) { continue }
            // The end within reach is finished by an exact pass at once:
            // the binding's move lands short by whatever the estimates
            // were off.
            let endInReach = flight.target == .end
                && FeedViewport.endIsNear(liveEnd, height: viewportHeight) == true
            if sinceAssert >= (endInReach ? .milliseconds(30) : .milliseconds(150)) {
                assert(mayDetour: true)
            }
        }
        if self.generation == generation { finish("out of time") }
    }

    private func finish(_ why: String) {
        guard let flight else { return }
        trace?("\(why): \(flight.target)")
        self.flight = nil
        generation &+= 1
        guard attached else { return }
        refresh()
        viewportChanged()
    }

    /// A hold's prompt correction: the moment the frames show the open
    /// isn't where it was put, on the next turn rather than at the next
    /// poll.
    private func holdCheck() {
        guard let flight, flight.holds, !isPlaced(flight.target) else { return }
        // Only against something that has reported: an unrealized target
        // is the poll's to chase.
        switch flight.target {
        case .end: guard liveEnd != nil || newestRow().map({ rows[$0] != nil }) == true else { return }
        default: guard let row = flight.target.row, rows[row] != nil else { return }
        }
        assertSoon()
    }

    private func assertSoon(evenIfPlaced: Bool = false) {
        guard !assertPending, let flight, flight.promptAsserts < 40 else { return }
        assertPending = true
        self.flight?.promptAsserts += 1
        let generation = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            assertPending = false
            guard self.generation == generation, let flight = self.flight,
                  flight.exactNext == nil
            else { return }
            dropStaleFrames()
            guard evenIfPlaced || !isPlaced(flight.target) else { return }
            assert(mayDetour: false)
        }
    }

    /// One assertion of the target in flight: the exact move where its
    /// row is realized, the coarse one where it isn't. `mayDetour` lets an
    /// assertion that finds the coarse move already made — and the row
    /// still not there — take the way round (`approach`).
    private func assert(mayDetour: Bool) {
        guard let flight else { return }
        self.flight?.lastAssert = clock.now
        self.flight?.asserts += 1
        switch flight.target {
        case .end:
            assertEnd(mayDetour: mayDetour, first: flight.asserts == 0 && !flight.holds)
        case .marker(let row):
            if !hasMarker() {
                assertRow(row, top: viewportHeight * 0.25, coarse: Self.quarter, mayDetour: mayDetour)
            } else if endLimits(row) {
                assertEnd(mayDetour: false)
            } else if rows[row] != nil || !mayDetour {
                bind(Self.markerId, at: Self.quarter)
                scroll(to: Self.markerId, anchor: Self.quarter, animated: flight.animated)
            } else {
                approach(Self.markerId, row: row, at: Self.quarter)
            }
        case .message(let row):
            if endLimits(row) {
                assertEnd(mayDetour: false)
            } else {
                assertRow(
                    row, top: viewportHeight * 0.25, coarse: Self.quarter,
                    mayDetour: mayDetour, animated: flight.animated)
            }
        case .parked(let position):
            assertRow(
                position.id,
                top: rows[position.id].map {
                    position.wantedTop(rowHeight: $0.height, viewportHeight: viewportHeight)
                },
                coarse: UnitPoint(x: 0.5, y: position.anchorY), mayDetour: mayDetour)
        case .reveal(let row, let movingUp):
            assertReveal(row, movingUp: movingUp)
        }
    }

    /// Asserts a row at `top`: exactly where it is realized (its height
    /// is known), coarsely through the binding where it isn't.
    private func assertRow(
        _ row: Int, top: CGFloat?, coarse: UnitPoint, mayDetour: Bool, animated: Bool = false
    ) {
        if let top, rows[row] != nil {
            scrollRow(row, top: top, animation: animated ? .easeOut(duration: 0.2) : nil)
        } else if mayDetour {
            approach(Self.rowId(row), row: row, at: coarse)
        } else {
            bind(Self.rowId(row), at: coarse)
        }
    }

    /// Puts a realized row's top at `top`, exactly: by the unit anchor
    /// its real height gives (`FeedViewport.unitAnchor`), through the
    /// proxy. In two moves when the binding isn't on the row yet: a
    /// change of binding is itself a move — to the nearest anchor in
    /// range, which is all the binding is trusted with — and made in the
    /// same turn it lands after the exact one and undoes it. So the
    /// binding goes first, alone, and the exact move follows a turn
    /// later.
    private func scrollRow(
        _ row: Int, top: CGFloat, animation: Animation?, bindFirst: Bool = true
    ) {
        guard let proxy, let frame = rows[row] else { return }
        let id = Self.rowId(row)
        let y = FeedViewport.unitAnchor(
            top: top, rowHeight: frame.height, viewportHeight: viewportHeight) ?? 0
        if bindFirst, anchorId != id, flight != nil {
            let coarse = UnitPoint(x: 0.5, y: min(max(y, 0), 1))
            if let animation {
                withAnimation(animation) { bind(id, at: coarse) }
            } else {
                bind(id, at: coarse)
            }
            flight?.exactNext = (row, top, animation)
            flight?.lastAssert = clock.now
            return
        }
        if let animation {
            withAnimation(animation) { proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: y)) }
        } else {
            proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: y))
        }
    }

    private func assertEnd(mayDetour: Bool, first: Bool = false) {
        guard liveEnd == nil, let newest = newestRow() else {
            // The end is in reach. Resting there, the scroll view has put
            // the binding on the sentinel itself, and carries the
            // viewport along as content arrives, in the same layout
            // pass: nothing to do at first. Otherwise the proxy — never
            // the binding, which is not to be pointed at the sentinel
            // (`coarseAnchor`).
            if !first || anchorId != Self.endId {
                proxy?.scrollTo(Self.endId, anchor: .bottom)
            }
            return
        }
        // Out of reach: by way of the newest message.
        if let frame = rows[newest] {
            if frame.maxY > 0, frame.maxY <= viewportHeight + 1 {
                // It is all the way up: the sentinel is the next thing
                // under it.
                proxy?.scrollTo(Self.endId, anchor: .bottom)
            } else {
                scrollRow(newest, top: viewportHeight - frame.height, animation: nil)
            }
        } else if mayDetour {
            approach(Self.rowId(newest), row: newest, at: .bottom)
        } else {
            bind(Self.rowId(newest), at: .bottom)
        }
    }

    /// A move at a row the lazy stack hasn't realized. The binding takes
    /// any child's id, but lands by estimated heights — and where one
    /// post dwarfs the rest, the estimate can put the viewport where the
    /// row isn't: in space that realizes nothing at all, or against an
    /// estimated end of content that stops short of it. The binding is
    /// then already on the target, so writing it again changes nothing,
    /// and the row has no height to place it by.
    ///
    /// So, in order: the binding's jump, once. Then steps toward the
    /// target from the nearest realized row, whose neighbors realize at
    /// their true heights — sure progress, a viewport at a time. And
    /// where a step gets nowhere (the estimated end of content can stop
    /// short of the rows beyond it), away and back: the binding goes to
    /// the realized row farthest from the target, and the jump back,
    /// computed from there, lands.
    private func approach(_ id: String, row: Int, at coarse: UnitPoint) {
        guard let flight else { return }
        if flight.away {
            self.flight?.away = false
            self.flight?.steppedFrom = nil
            bind(id, at: coarse)
            return
        }
        if !flight.jumped {
            self.flight?.jumped = true
            if anchorId != id {
                bind(id, at: coarse)
                return
            }
        }
        let nearest = rows.keys.min { abs($0 - row) < abs($1 - row) }
        if let nearest, nearest != flight.steppedFrom, step(from: nearest, toward: row) {
            self.flight?.steppedFrom = nearest
            return
        }
        // No row to step from, or the last step realized nothing nearer.
        let farthest = rows.keys.max { abs($0 - row) < abs($1 - row) }
        if let away = farthest ?? newestRow(), away != row {
            trace?("away to \(away) and back")
            self.flight?.away = true
            bind(Self.rowId(away), at: .bottom)
        }
    }

    /// One step toward `row` from a realized neighbor, placed with its
    /// far edge just inside the viewport so what lies beyond it fills the
    /// rest — and realizes.
    private func step(from neighbor: Int, toward row: Int) -> Bool {
        guard viewportHeight > 0, let frame = rows[neighbor] else { return false }
        let towardNewer = neighbor < row
        trace?("step \(towardNewer ? "down" : "up") from \(neighbor)")
        scrollRow(
            neighbor,
            top: towardNewer ? viewportHeight * 0.1 - frame.height : viewportHeight * 0.9,
            animation: nil)
        return true
    }

    /// Points the binding at a child, placed as given. Edges only: a
    /// same-value write would still notify.
    private func bind(_ id: String, at placement: UnitPoint) {
        if anchorPlacement != placement { anchorPlacement = placement }
        if anchorId != id {
            trace?("bind \(id)")
            anchorId = id
        }
    }

    private func scroll(to id: String, anchor: UnitPoint, animated: Bool) {
        guard let proxy else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: anchor) }
        } else {
            proxy.scrollTo(id, anchor: anchor)
        }
    }

    // MARK: - Rescues

    /// At rest somewhere no reader scrolls to: past the feed's end (blank
    /// space under the last row), or showing no rows at all. Both are
    /// where a move computed from estimated heights lands — a newest
    /// message aimed above empty space, content arriving beside a post
    /// that dwarfs the rest — and the scroll view believes there is
    /// content there, so it never corrects itself; the reader had to
    /// scroll to shake it loose. Checked after each layout pass, and
    /// acted on only once it has lasted: a stack mid-rebuild shows no
    /// rows for a moment and puts them back by itself.
    private func checkAtRest() {
        // macOS only: that is where these failures show and where the
        // rescue was measured. (On iPadOS the scroll view's rects thrash
        // during live window resizes, and re-asserting a position fought
        // the resize.)
        #if os(macOS)
        guard needsRescue else {
            restCheck?.cancel()
            restCheck = nil
            return
        }
        guard restCheck == nil else { return }
        restCheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self else { return }
            restCheck = nil
            guard !Task.isCancelled, attached, needsRescue else { return }
            trace?(isPastEnd ? "past the end" : "blank")
            rescue()
        }
        #endif
    }

    private var needsRescue: Bool {
        guard attached, flight == nil, !phaseScrolling, viewportHeight > 0, rescues < 3
        else { return false }
        return isPastEnd || (!rowsOnScreen && newestRow() != nil)
    }

    private var isPastEnd: Bool {
        FeedViewport.isPastEnd(liveEnd, height: viewportHeight)
            // Content shorter than the viewport has nowhere to go.
            && contentOffset > 1
    }

    /// Back to where the reader was — parked on every tick that had rows
    /// on screen — and not to the row the binding happens to hold: that
    /// is only whichever one crossed its anchor last, and bottom-aligning
    /// it threw a reader out of the middle of a tall post to its last
    /// line.
    private func rescue() {
        rescues += 1
        if flight != nil {
            assert(mayDetour: true)
        } else if !landed {
            // Nowhere to go back to yet: the open itself is still owed.
            begin(opening)
        } else if !isPastEnd, case .row(let row)? = memory?.position, hasRow(row.id) {
            begin(.parked(row))
        } else {
            begin(.end)
        }
    }

    // MARK: - Selection reveals

    /// Whether the row sits acceptably in the viewport (top clear of the
    /// pinned header; tall rows only need their top placed). The lenient
    /// gate: an already-visible row is never scrolled. A tall row picked
    /// with the pointer is placed wherever it is — the click landed on
    /// the part being read, and revealing its top threw that away.
    private func revealPlaced(_ row: Int, fromPointer: Bool) -> Bool {
        guard viewportHeight > 0, let frame = rows[row] else { return false }
        if frame.height > viewportHeight * 0.8 {
            if fromPointer {
                return frame.maxY > Self.headerClearance && frame.minY < viewportHeight
            }
            return frame.minY >= Self.headerClearance
                && frame.minY <= viewportHeight * 0.25
        }
        return frame.minY >= Self.headerClearance && frame.maxY <= viewportHeight
    }

    /// A reveal has landed: fully visible AND at the direction-appropriate
    /// end. A coarse move can land the row at the wrong extreme (bottom
    /// of the screen while keying up); this keeps the placement running
    /// until the exact directional pass has placed it.
    private func revealSettled(_ row: Int, movingUp: Bool) -> Bool {
        guard viewportHeight > 0, let frame = rows[row] else { return false }
        if frame.height > viewportHeight * 0.8 {
            return frame.minY >= Self.headerClearance
                && frame.minY <= viewportHeight * 0.25
        }
        guard frame.minY >= Self.headerClearance, frame.maxY <= viewportHeight
        else { return false }
        return movingUp
            ? frame.minY <= viewportHeight * 0.55
            : frame.maxY >= viewportHeight * 0.45
    }

    /// One reveal assertion. A realized row is placed exactly; an
    /// unrealized one has no height to place by, so it is approached
    /// first — bottom-anchored, so the row lands fully visible and
    /// realized. The poll then verifies or refines.
    private func assertReveal(_ row: Int, movingUp: Bool) {
        guard let frame = rows[row] else {
            approach(Self.rowId(row), row: row, at: .bottom)
            return
        }
        let tall = viewportHeight > 0 && frame.height > viewportHeight * 0.8
        // Top edge at 8% of the viewport — below the pinned header — or
        // bottom edge at 92%, clear of the viewport bottom.
        let top = movingUp || tall
            ? viewportHeight * 0.08
            : viewportHeight * 0.92 - frame.height
        scrollRow(row, top: top, animation: .easeInOut(duration: 0.2))
    }
}

// MARK: - Wiring

/// Installs the feed's scroll configuration on its scroll view and
/// reports what the scroll view does to the scroller. Its own modifier,
/// so only it — not the feed — re-evaluates as the position binding
/// changes with every row that crosses the anchor.
struct FeedScrolling: ViewModifier {
    @Bindable var scroller: FeedScroller

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .defaultScrollAnchor(.bottom)
                // Explicitly for size changes too, the viewport's included:
                // the window's opening layout shrinks it (its toolbar grows
                // in a pass late), and kept at its top, a bottom open slid
                // off the bottom.
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollPosition(id: $scroller.anchorId, anchor: scroller.anchorPlacement)
                .onScrollPhaseChange { _, phase in
                    scroller.phaseChanged(phase)
                }
                // One geometry observer (two separate ones double-fired
                // per frame).
                .onScrollGeometryChange(for: FeedScroller.Geometry.self) { geometry in
                    FeedScroller.Geometry(geometry)
                } action: { old, new in
                    scroller.geometryChanged(from: old, to: new)
                }
                .onAppear { scroller.attach(proxy) }
                .onDisappear { scroller.detach() }
        }
    }
}

extension View {
    /// A message row in the feed: reports its live frame to the scroller.
    func feedRow(_ row: Int, scroller: FeedScroller) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .scrollView)
        } action: { frame in
            scroller.rowFrameChanged(row, frame)
        }
        .onDisappear { scroller.rowDisappeared(row) }
    }

    /// The feed's end sentinel: reports where the feed really ends. The
    /// id goes on outermost — the scroll view resolves a target's id on
    /// the layout's direct child, and with it buried under the frame
    /// reporting the binding found nothing to hold.
    func feedEnd(scroller: FeedScroller) -> some View {
        onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .scrollView)
        } action: { frame in
            scroller.endFrameChanged(frame)
        }
        .onDisappear { scroller.endDisappeared() }
        .id(FeedScroller.endId)
    }
}
