// Copyright (C) 2026 Twarge LLC
// SPDX-License-Identifier: Apache-2.0
//
// Checks the feed's scroll controller (Zephyr/Views/FeedScroller.swift)
// outside the app: a synthetic feed of fixed-height rows, laid out and
// wired up as MessageFeedList's is — rows in runs under conversation
// headers, the floating header over them, the stack inset, a bar in the
// bottom safe area — driven with real wheel events in a small window,
// with a check on where the viewport ends up after each move.
//
// The cases are the ones a lazy stack gets wrong when its height estimates
// are thrown off — above all by a post taller than the window: opening at
// the end, on a message or on the NEW marker; reading inside the tall post
// while messages arrive and the feed re-renders; leaving and coming back;
// the window replaced under an open feed; selection reveals.
//
//   make scroll-check                 every case (about three minutes)
//   make scroll-check ARGS=restore    one section
//   make scroll-check ARGS=-trace     with the scroller's placement trace
//
// It opens a window in the corner of the main screen and exits non-zero if
// a check fails.

import AppKit
import SwiftUI

enum Item: Identifiable, Equatable {
    case row(Int, CGFloat)
    case marker
    var id: String {
        switch self {
        case .row(let id, _): FeedScroller.rowId(id)
        case .marker: FeedScroller.markerId
        }
    }
}

@MainActor @Observable final class SyntheticFeed {
    var items: [Item] = []
    /// Bumped to re-render the feed with nothing else changed.
    var tick = 0
    @ObservationIgnored var scroller: FeedScroller!
    @ObservationIgnored let pinned = FeedPinnedHeader()
    @ObservationIgnored var opening: FeedScroller.Target = .end
    @ObservationIgnored var markerItemExists = true
    @ObservationIgnored let memory = FeedScrollMemory()
    @ObservationIgnored var offset: CGFloat = 0
    @ObservationIgnored var content: CGFloat = 0

    var rowIds: [Int] { items.compactMap { if case .row(let id, _) = $0 { id } else { nil } } }

    /// Rows in runs of eight under a header, as a channel feed's topics
    /// are. The marker rides with the row it sits above, so placing it
    /// doesn't regroup the runs — as it doesn't in the app, where runs
    /// are conversations.
    var sections: [(first: Int, items: [Item])] {
        var out: [(Int, [Item])] = []
        var run: [Item] = []
        var count = 0
        func close() {
            let first = run.compactMap { if case .row(let id, _) = $0 { id } else { nil } }.first
            if let first { out.append((first, run)) }
            run = []
            count = 0
        }
        for item in items {
            if case .row(let id, _) = item {
                // Runs start at fixed rows, whatever else is in the feed.
                if count == 8 || (id - 1) % 8 == 0 && count > 0 { close() }
                count += 1
            }
            run.append(item)
        }
        close()
        return out
    }

    func run(of row: Int) -> FeedRun? {
        for section in sections {
            let rows = section.items.compactMap { if case .row(let id, _) = $0 { id } else { nil } }
            guard rows.contains(row), let last = rows.last else { continue }
            var leadIn: CGFloat = 0
            if case .marker = section.items.first { leadIn = 26 }
            return FeedRun(firstRow: section.first, lastRow: last, leadIn: leadIn)
        }
        return nil
    }

    func makeScroller() -> FeedScroller {
        let s = FeedScroller(
            opening: opening, markerItemExists: markerItemExists, memory: memory,
            newestRow: { [weak self] in self?.rowIds.last },
            hasRow: { [weak self] id in self?.rowIds.contains(id) ?? false },
            hasMarker: { [weak self] in self?.items.contains(.marker) ?? false })
        if CommandLine.arguments.contains("-trace") { s.trace = { print("      · \($0)") } }
        s.onLayout = { [weak self, weak s] in
            guard let self, let s else { return }
            pinned.update(rows: s.rows, viewportHeight: s.viewportHeight) { self.run(of: $0) }
        }
        scroller = s
        return s
    }
}

struct SyntheticFeedView: View {
    let model: SyntheticFeed
    @State var scroller: FeedScroller

    init(model: SyntheticFeed) {
        self.model = model
        _scroller = State(initialValue: model.makeScroller())
    }

    func header(_ first: Int) -> some View {
        Text("Run from \(first)")
            .font(.caption.bold())
            .frame(maxWidth: .infinity, minHeight: 27, maxHeight: 27, alignment: .leading)
            .padding(.horizontal, 8)
            .background(.blue.opacity(0.25), in: .rect(cornerRadius: 6))
            .background(.background, in: .rect(cornerRadius: 6))
            .padding(.top, 8)
    }

    var body: some View {
        let _ = model.tick
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.sections, id: \.first) { section in
                    Section {
                        ForEach(section.items) { item in
                            switch item {
                            case .marker:
                                Text("NEW").frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                                    .background(.red.opacity(0.2))
                            case .row(let id, let height):
                                Text("\(id)")
                                    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
                                    .background(height > 500 ? Color.yellow.opacity(0.3) : Color.gray.opacity(0.1))
                                    .border(.gray.opacity(0.3))
                                    .feedRow(id, scroller: scroller)
                            }
                        }
                    } header: {
                        FeedRunHeader(pinned: model.pinned, firstRow: section.first) {
                            header(section.first)
                        }
                        .id("hdr-\(section.first)")
                    }
                }
                Color.clear.frame(height: 12).feedEnd(scroller: scroller)
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .allowsHitTesting(!scroller.pausesHitTesting)
        }
        .modifier(FeedScrolling(scroller: scroller))
        .overlay(alignment: .top) {
            FeedFloatingHeader(pinned: model.pinned) { first in
                header(first).padding(.horizontal, 16)
            }
        }
        .onScrollGeometryChange(for: CGPoint.self) { g in
            CGPoint(x: g.contentOffset.y, y: g.contentSize.height)
        } action: { _, new in
            model.offset = new.x
            model.content = new.y
        }
        // The compose bar.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Text("Message").frame(maxWidth: .infinity, minHeight: 70).background(.bar)
        }
    }
}

final class CheckWindow: NSWindow {
    override var canBecomeKey: Bool { false }
}

@MainActor var failures = 0
@MainActor var checks = 0

@MainActor final class Driver {
    var model = SyntheticFeed()
    var window: NSWindow!
    var s: FeedScroller { model.scroller }
    var h: CGFloat { s.viewportHeight }

    func rows(_ range: ClosedRange<Int>, height: CGFloat = 44) -> [Item] { range.map { .row($0, height) } }
    func mixed(_ range: ClosedRange<Int>, tall: Set<Int> = []) -> [Item] {
        range.map { i in .row(i, tall.contains(i) ? 2500 : (i % 7 == 0 ? 400 : (i % 3 == 0 ? 90 : 44))) }
    }

    func show() {
        let screen = NSScreen.main!.visibleFrame
        window = CheckWindow(
            contentRect: NSRect(x: screen.maxX - 440, y: screen.minY + 20, width: 420, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Feed scroll check"
        window.contentView = NSHostingView(rootView: SyntheticFeedView(model: model))
        window.orderFrontRegardless()
    }

    func fresh(_ items: [Item], opening: FeedScroller.Target, markerItemExists: Bool = true, keepMemory: Bool = false) async {
        window?.close()
        let old = model
        model = SyntheticFeed()
        if keepMemory { model.memory.position = old.memory.position }
        model.items = items
        model.opening = opening
        model.markerItemExists = markerItemExists
        show()
        await pause(500)
        await settled()
    }

    /// Waits out a placement in flight (an open holds for 1.5s).
    func settled() async {
        for _ in 0..<60 {
            if case .placing = s.mode { await pause(50) } else { return }
        }
    }

    func scrollView() -> NSScrollView? {
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView { return s }
            for sub in v.subviews { if let s = find(sub) { return s } }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    /// A real wheel scroll: positive = toward older.
    func wheel(_ total: CGFloat, settle: Int = 400) async {
        guard let sv = scrollView() else { print("!! no NSScrollView"); return }
        let steps = max(1, Int(abs(total) / 40))
        for _ in 0..<steps {
            if let cg = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: Int32(total / CGFloat(steps)), wheel2: 0, wheel3: 0),
               let ev = NSEvent(cgEvent: cg) {
                sv.scrollWheel(with: ev)
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        try? await Task.sleep(for: .milliseconds(settle))
    }

    func pause(_ ms: Int = 400) async { try? await Task.sleep(for: .milliseconds(ms)) }

    // What is really on screen. (`covered` counts message rows only: the
    // headers between runs, and the marker, leave it short of 100%.)
    func frame(_ id: Int) -> CGRect? { s.rows[id] }
    var covered: CGFloat {
        guard h > 0 else { return 0 }
        var c: CGFloat = 0
        for (_, r) in s.rows { c += max(0, min(r.maxY, h) - max(r.minY, 0)) }
        return c / h
    }
    /// The feed's real end, from its last row (the sentinel is 12pt under it).
    var endGap: CGFloat? { model.rowIds.last.flatMap { frame($0) }.map { $0.maxY + 12 - h } }
    var atEnd: Bool { endGap.map { abs($0) <= 2 } ?? false }

    func check(_ ok: Bool, _ what: String) {
        checks += 1
        print((ok ? "  PASS " : "  FAIL ") + what)
        if !ok {
            failures += 1
            print(String(format: "       offset=%.0f content=%.0f view=%.0f covered=%.0f%% mode=\(s.mode) anchor=\(s.anchorId ?? "nil") endGap=%@",
                model.offset, model.content, h, covered * 100, endGap.map { String(format: "%.0f", $0) } ?? "unrealized"))
        }
    }
    func section(_ name: String) { print("== " + name) }
    func run() async {
        let only = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
        let all: [(String, () async -> Void)] = [
            ("opens", opens), ("reading", reading), ("restore", restore),
            ("targets", targets), ("moves", moves), ("replaced", replaced),
            ("reveal", reveal), ("rests", rests),
        ]
        for (name, body) in all where only == nil || only == name { await body() }
        print(failures == 0 ? "== all \(checks) checks passed" : "== \(failures) of \(checks) FAILED")
        exit(failures > 0 ? 1 : 0)
    }

    let tallPost = 100

    var convo: [Item] { rows(1...40) + [.row(tallPost, 3000)] + rows(101...110) }

    // MARK: Scenarios

    func opens() async {
        section("opening at the end")
        await fresh(mixed(1...100, tall: [97]), opening: .end)
        check(atEnd && covered > 0.8, "tall post near the end: opens on the true end, nothing blank")
        check(s.mode == .following && s.nearBottom, "…and is following")
        for below in [3, 5, 6, 7, 8, 10, 14] {
            await fresh(rows(1...40) + [.row(tallPost, 3000)] + rows(101...(100 + below)), opening: .end)
            check(atEnd && covered > 0.8, "tall post with \(below) rows under it: opens on the true end, nothing blank")
        }
        for tall in [900, 1200, 2000, 6000] as [CGFloat] {
            await fresh(rows(1...40) + [.row(tallPost, tall)] + rows(101...108), opening: .end)
            check(atEnd && covered > 0.8, "a \(Int(tall))pt post with 8 rows under it: opens on the true end")
        }
        await fresh(rows(1...3), opening: .end)
        check(s.nearBottom && covered > 0.2, "content shorter than the viewport: at the end")
    }

    func reading() async {
        section("reading a post taller than the window")
        await fresh(rows(1...40) + [.row(tallPost, 3000)], opening: .end)
        check(atEnd, "tall post is the newest message: opens at its end")
        await wheel(1500)
        let before = frame(tallPost)
        check(s.mode == .reading && !s.nearBottom, "1500pt up, inside it: reading, not at the end")
        model.items.append(.row(200, 44))
        s.followArrival()
        await pause(500)
        check(frame(tallPost) == before, "a message arrives: the post does not move")
        model.items.append(.row(201, 300))
        s.followArrival()
        await pause(500)
        check(frame(tallPost) == before, "another, taller: still does not move")
        if case .row(let parked)? = model.memory.position {
            check(parked.id == tallPost, "the parked position is inside the tall post")
        } else {
            check(false, "the parked position is inside the tall post")
        }
        await wheel(-1900)
        check(atEnd && s.mode == .following, "scrolled back down: following again")
        model.items.append(.row(202, 120))
        s.followArrival()
        await pause(900)
        check(atEnd && covered > 0.8 && (frame(202)?.maxY ?? 0) <= h, "a message arrives at the end: followed")
    }

    func restore() async {
        section("leaving and coming back")
        for (name, up) in [("under the tall post", 200), ("inside the tall post", 2000),
                           ("deeper inside it", 3000), ("above it", 3900), ("far above it", 4500)] as [(String, CGFloat)] {
            await fresh(convo, opening: .end)
            await wheel(up)
            guard case .row(let parked)? = model.memory.position, let before = frame(parked.id) else {
                check(false, "\(name): a position is parked")
                continue
            }
            await fresh(convo, opening: .parked(parked), keepMemory: true)
            await pause(500)
            let after = frame(parked.id)
            let drift = after.map { abs($0.minY - before.minY) } ?? .infinity
            check(drift < 3 && covered > 0.8, String(format: "\(name): back within %.0fpt (row \(parked.id))", drift))
        }
        await fresh(convo, opening: .end)
        await wheel(2000)
        await wheel(-2600)
        if case .bottom? = model.memory.position { check(true, "back at the end: parked as the end") }
        else { check(false, "back at the end: parked as the end") }
    }

    func targets() async {
        section("opening on a message or the NEW marker")
        // A notification for the newest message, a tall post in the window.
        await fresh(mixed(1...100, tall: [96]), opening: .message(100))
        check(atEnd && covered > 0.8, "newest message, tall post above: lands at the end, nothing blank")
        check((frame(100).map { $0.minY >= 0 && $0.maxY <= h }) ?? false, "…with the message in view")
        await fresh(mixed(1...100, tall: [96]), opening: .message(60))
        await pause(600)
        check(abs((frame(60)?.minY ?? -999) - h * 0.25) < 4, "a message mid-window: its top on the quarter line")
        await fresh(mixed(1...100, tall: [96]), opening: .message(96))
        await pause(600)
        check(abs((frame(96)?.minY ?? -999) - h * 0.25) < 4, "the tall post itself: its top on the quarter line")
        await fresh(convo, opening: .message(20))
        await pause(800)
        check(abs((frame(20)?.minY ?? -999) - h * 0.25) < 4 && covered > 0.8, "a message above a tall post: lands on it")
        // One unread: the marker sits above the newest message.
        var items = mixed(1...100, tall: [96])
        items.insert(.marker, at: items.count - 1)
        await fresh(items, opening: .marker(row: 100))
        check(atEnd && covered > 0.8, "NEW marker above the newest message: at the end, nothing blank")
        var deep = mixed(1...100, tall: [96])
        deep.insert(.marker, at: 50)
        await fresh(deep, opening: .marker(row: 51))
        await pause(600)
        let top = frame(51)?.minY ?? -999
        check(top >= h * 0.25 - 4 && top <= h * 0.25 + 60, "NEW marker mid-window: in the upper quarter")
        // A warm reopen aims at arrivals before their marker exists.
        await fresh(mixed(1...100), opening: .marker(row: 80), markerItemExists: false)
        check(abs((frame(80)?.minY ?? -999) - h * 0.25) < 4, "marker not placed yet: opens on its row")
        var late = mixed(1...100)
        late.insert(.marker, at: 79)
        model.items = late
        await pause(300)
        check((frame(80).map { $0.minY >= h * 0.25 - 4 && $0.minY <= h * 0.25 + 60 }) ?? false, "…and stays there as the marker lands above it")
    }

    func moves() async {
        section("moves the feed asks for")
        await fresh(convo, opening: .end)
        await wheel(3600)
        s.place(.end)
        await pause(900)
        check(atEnd && s.mode == .following, "jump to latest from deep history: at the end")
        await wheel(3600)
        s.place(.message(105), animated: false)
        await pause(900)
        check(atEnd || abs((frame(105)?.minY ?? -999) - h * 0.25) < 4, "a link to a message near the end: placed, or held at the end")
        check((frame(105).map { $0.minY >= 0 && $0.maxY <= h }) ?? false, "…with the message in view")
        // The reader overrules a placement.
        await wheel(3600)
        s.place(.end)
        await wheel(400, settle: 1300)
        check(!atEnd && s.mode == .reading, "scrolling during a placement ends it")
    }

    func replaced() async {
        section("the window replaced under an open feed")
        var items = mixed(1...100, tall: [96])
        items.insert(.marker, at: items.count - 1)
        await fresh(items, opening: .message(100))
        var next = mixed(40...100, tall: [96])
        next.insert(.marker, at: next.count - 1)
        model.items = next
        await pause(900)
        check(covered > 0.8, "server answer swaps the window: nothing blank")
        check((frame(100).map { $0.minY >= 0 && $0.maxY <= h }) ?? false, "…and the target is still in view")
        model.items = mixed(40...100, tall: [96])
        s.place(.end)
        await pause(700)
        check(atEnd && covered > 0.8, "marker removed, then pinned to the end: at the end")
    }

    /// Scroll, stop, scroll, stop — and re-render — inside a tall post.
    /// The end of every scroll re-renders the feed (the hover pause
    /// lifts), which is when a stack with pinned headers re-applied the
    /// position binding and threw the reader somewhere else.
    func rests() async {
        section("resting inside a tall post between scrolls")
        await fresh(rows(1...40) + [.row(tallPost, 3000)] + rows(101...103), opening: .end)
        for (i, dy) in ([500, 400, 600, 300, -350, -500, 700, 900] as [CGFloat]).enumerated() {
            await wheel(dy, settle: 150)
            let before = frame(tallPost)
            await pause(900)
            let after = frame(tallPost)
            let held = before.flatMap { b in after.map { abs(b.minY - $0.minY) < 1.5 } } ?? false
            check(held, "rest #\(i + 1): the post stays where the scroll left it")
        }
        check(s.mode == .reading, "…and nothing was being placed")
        check(model.pinned.run == model.run(of: tallPost)?.firstRow, "the tall post's header is the one floating")
        for i in 1...3 {
            let before = frame(tallPost)
            model.tick += 1
            await pause(500)
            check(before != nil && frame(tallPost) == before, "re-render #\(i) at rest: the post does not move")
        }
        await wheel(-1500, settle: 200)
        await wheel(-1500)
        check(atEnd && s.mode == .following, "scrolled down to the end: following")
    }

    func reveal() async {
        section("selection reveals")
        await fresh(convo, opening: .end)
        await wheel(1800)
        let before = frame(tallPost)
        s.reveal(tallPost, movingUp: false, fromPointer: true) { true }
        await pause(700)
        check(frame(tallPost) == before, "clicking the tall post mid-read: it stays put")
        s.reveal(tallPost, movingUp: true, fromPointer: false) { true }
        await pause(900)
        check(abs((frame(tallPost)?.minY ?? -999) - h * 0.08) < 4, "keying up onto it: its top is revealed")
        s.reveal(20, movingUp: true, fromPointer: false) { true }
        await pause(1200)
        check((frame(20).map { $0.minY >= FeedScroller.headerClearance && $0.maxY <= h }) ?? false,
              "keying to a row far above, unrealized: brought fully into view")
    }
}

@main struct FeedScrollCheck {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let driver = Driver()
        Task { @MainActor in await driver.run() }
        app.run()
    }
}
