import SwiftUI
import TipKit
import ZulipAPI
import ZulipContent
import ZulipModel

/// The scrolling message feed shared by topic/DM transcripts and the channel
/// feed. Flat, left-aligned, sender-grouped rows with day separators; the
/// channel feed additionally interleaves clickable topic headers.
///
/// Scroll behavior belongs to `FeedScroller`: the feed tells it what it
/// wants — open here, follow this arrival, land on that message, reveal
/// the selection — and draws from the three things it publishes.
struct MessageFeedList: View {
    /// How conversation-run headers render: hidden (single-topic/DM
    /// transcripts), topic name only (a channel's own feed), or
    /// "#channel › topic" (cross-channel views like Mentions).
    enum HeaderMode {
        case hidden
        case topicOnly
        case channelAndTopic
    }

    let store: PerAccountStore
    let model: MessageListModel
    let cache: MessageContentCache
    var headerMode = HeaderMode.hidden
    /// Search results: render `match_content` (server-marked term highlights)
    /// instead of the plain content.
    var useMatchHighlights = false
    var onHeaderTap: ((ConversationKey) -> Void)?
    /// Cross-conversation feeds (Combined, Mentions, Starred, Search):
    /// the hover/tap controls show a go-to-conversation jump in place of
    /// quoted reply (which belongs to in-conversation views).
    var showsConversationJump = false
    /// Topic/DM transcripts: messages arriving while the reader is at the
    /// bottom and present are marked read; arrivals nobody saw (away,
    /// scrolled up, read marking paused) wait until someone does.
    let conversation: ConversationKey?
    var automaticReads: Bool {
        !ScreenshotMode.isOn && store.automaticallyMarksRead(in: model.narrow)
    }
    var marksArrivalsRead: Bool { conversation != nil && automaticReads }
    /// Cross-conversation feeds: a message scrolled into view is marked
    /// read (batched).
    var marksReadOnView: Bool { conversation == nil && automaticReads }
    /// Warm-cache plumbing: where the viewport sits, recorded every scroll
    /// tick and read back on a warm reopen to land exactly there.
    var scrollMemory: FeedScrollMemory?
    /// A message link's (or a clicked notification's) message, when the
    /// feed is being opened for it: the open lands there, ahead of the
    /// unread marker or a parked position. Read once, in init — the
    /// target must be the anchor before the first layout.
    var linkTarget: Int?

    @Environment(KeyboardRouter.self) var keys
    /// The feed's scroll position and everything that moves it.
    @State var scroller: FeedScroller
    /// A warm reopen found unreads that arrived while the feed was parked
    /// at the bottom: the NEW marker re-aims here on first appear
    /// (consumed one-shot — init must stay side-effect free).
    @State var pendingMarkerReaim: Int?
    /// The unread the opening anchor targeted (nil = a bottom open).
    /// Compared against the server's answer when it replaces an offline
    /// preview: a differing marker re-runs the opening scroll.
    @State var openingMarkerId: Int?
    @State var quickLook = FeedQuickLook()
    /// Rows seen but not yet flushed as read. A reference box, not
    /// observed state: nothing draws from it, and as state every row
    /// scrolling into view re-rendered the feed — which re-fired the
    /// visibility observer within the frame ("tried to update multiple
    /// times per frame").
    final class PendingReads {
        var ids: Set<Int> = []
        var flushTask: Task<Void, Never>?
    }
    @State var pendingReads = PendingReads()
    /// Transcript arrivals (`marksArrivalsRead`) not yet marked read, and
    /// whether a reader is present. A box for the same reason as
    /// `pendingReads`.
    final class ArrivalReads {
        var ids: Set<Int> = []
        var readerPresent = true
    }
    @State var arrivalReads = ArrivalReads()
    /// `sections`, memoized: rebuilt only when the messages
    /// (`messagesVersion`), the NEW marker, or the day changes; selection
    /// moves and typing never rebuild it.
    final class SectionsMemo {
        var version: Int?
        var markerId: Int?
        var day: Date?
        var headerMode: HeaderMode?
        var sections: [FeedSection]?
        /// Each headed run, by every message in it — for the floating
        /// header, which goes by the row under the viewport's top.
        var runs: [Int: (run: FeedRun, key: ConversationKey)] = [:]
    }
    @State var sectionsMemo = SectionsMemo()
    /// Which conversation's header floats at the top of the feed.
    @State var pinnedHeader = FeedPinnedHeader()
    /// Mark-on-view feeds: the reader stepped away (inactive window,
    /// backgrounded app, sleeping or locked screen) with the feed parked
    /// at the bottom — `newestId` is the window's newest message at that
    /// moment. The feed keeps following arrivals unseen; the return
    /// re-aims at the first of them. Nil while present, or away
    /// mid-history (that viewport doesn't move).
    @State var awayAtBottom: (newestId: Int?, since: Date)?
    /// A send from this feed is awaiting its echo: the echo is revealed
    /// wherever the reader is, where an arrival from someone else is
    /// followed only from the end. Cleared when the last outbox row for
    /// this narrow resolves.
    @State var ownSendRevealPending = false

    init(
        store: PerAccountStore, model: MessageListModel, cache: MessageContentCache,
        headerMode: HeaderMode = .hidden, useMatchHighlights: Bool = false,
        onHeaderTap: ((ConversationKey) -> Void)? = nil,
        showsConversationJump: Bool = false,
        conversation: ConversationKey? = nil,
        scrollMemory: FeedScrollMemory? = nil,
        linkTarget: Int? = nil
    ) {
        self.store = store
        self.model = model
        self.cache = cache
        self.headerMode = headerMode
        self.useMatchHighlights = useMatchHighlights
        self.onHeaderTap = onHeaderTap
        self.showsConversationJump = showsConversationJump
        self.conversation = conversation
        self.scrollMemory = scrollMemory
        self.linkTarget = linkTarget
        // Where the feed opens — decided here, because the scroller must
        // have its target before the first layout pass. Decision only
        // (this init re-runs on every parent re-evaluation).
        //
        // A parked viewport position resumes exactly (a remembered row
        // must still be in the window — paging may have trimmed it).
        var restored = scrollMemory?.position
        if case .row(let row) = restored,
           !model.messages.contains(where: { $0.id == row.id })
        {
            restored = nil
        }
        // A feed parked at the bottom reopens at the first unread that
        // arrived while it was away — the logical resume point — not the
        // physical bottom; without fresh arrivals the bottom restore
        // stands. A catch-up feed resumes at its oldest unread wherever
        // it sits, exactly as its fresh open would: parked at the bottom
        // says nothing about what was skipped on the way there. onAppear
        // re-aims the marker once.
        var reaimId: Int?
        if case .bottom(let newestId) = restored,
           let unreadId = model.firstUnreadId(after: model.narrow.isCatchUpFeed ? nil : newestId)
        {
            reaimId = unreadId
            restored = nil
        }
        // A linked message outranks them all (the marker still re-aims:
        // that is where NEW shows, not where the open lands).
        let linked = linkTarget.flatMap { id in
            model.messages.contains { $0.id == id } ? id : nil
        }
        if linked != nil { restored = nil }
        _pendingMarkerReaim = State(initialValue: reaimId)
        _openingMarkerId = State(
            initialValue: reaimId
                ?? (restored == nil ? model.firstUnreadMarkerId : nil))
        let opening: FeedScroller.Target
        // The re-aim's marker isn't in the content until onAppear places
        // it: that open starts on the message row itself.
        var markerItemExists = true
        switch restored {
        case .bottom:
            opening = .end
        case .row(let row):
            opening = .parked(row)
        case nil:
            if let linked {
                opening = .message(linked)
            } else if let reaimId {
                opening = .marker(row: reaimId)
                markerItemExists = false
            } else if let markerId = model.firstUnreadMarkerId {
                opening = .marker(row: markerId)
            } else {
                opening = .end
            }
        }
        _scroller = State(initialValue: FeedScroller(
            opening: opening, markerItemExists: markerItemExists, memory: scrollMemory,
            newestRow: { model.messages.last?.id },
            hasRow: { id in model.messages.contains { $0.id == id } },
            hasMarker: { model.firstUnreadMarkerId != nil }))
    }

    var outboxMessages: [OutboxMessage] {
        store.outbox.filter {
            $0.destination.matches(narrow: model.narrow, selfUserId: store.selfUserId)
        }
    }


    enum Item: Identifiable {
        case daySeparator(String)
        case unreadMarker
        case message(Message, showHeader: Bool)

        var id: String {
            switch self {
            case .daySeparator(let label): "day-\(label)"
            case .unreadMarker: FeedScroller.markerId
            case .message(let message, _): FeedScroller.rowId(message.id)
            }
        }
    }

    /// One run of the feed: a conversation header plus the rows under it.
    /// The header floats at the top while its rows scroll and is pushed
    /// out as the last of them leaves (`FeedPinnedHeader` — not the lazy
    /// stack's pinned views, which re-apply the scroll position).
    struct FeedSection: Identifiable {
        var headerKey: ConversationKey?
        var headerFirstMessageId: Int?
        var items: [Item] = []
        var id: String { headerFirstMessageId.map { "sec-\($0)" } ?? "sec-lead" }
    }

    /// Messages interleaved with day separators, split into sections at
    /// conversation headers (multi-conversation feeds; header-less topic/DM
    /// transcripts collapse to one anonymous section). Consecutive messages
    /// from the same sender within 5 minutes coalesce under one header.
    var sections: [FeedSection] {
        let memo = sectionsMemo
        let today = Calendar.current.startOfDay(for: .now)
        if let cached = memo.sections, memo.markerId == model.firstUnreadMarkerId,
           memo.day == today, memo.version == model.messagesVersion,
           memo.headerMode == headerMode
        {
            return cached
        }
        let built = PerfLog.measure("FeedList.sections") { buildSections() }
        memo.version = model.messagesVersion
        memo.markerId = model.firstUnreadMarkerId
        memo.day = today
        memo.headerMode = headerMode
        memo.sections = built
        memo.runs = Self.runs(in: built)
        return built
    }

    /// The NEW marker's height, where it sits between a header and its
    /// run's first row.
    static let markerHeight: CGFloat = 26

    static func runs(in sections: [FeedSection]) -> [Int: (run: FeedRun, key: ConversationKey)] {
        var out: [Int: (run: FeedRun, key: ConversationKey)] = [:]
        for section in sections {
            guard let key = section.headerKey else { continue }
            let rows = section.items.compactMap { item -> Int? in
                if case .message(let message, _) = item { message.id } else { nil }
            }
            guard let first = rows.first, let last = rows.last else { continue }
            var markerLeads = false
            if case .unreadMarker = section.items.first { markerLeads = true }
            let run = FeedRun(
                firstRow: first, lastRow: last, leadIn: markerLeads ? markerHeight : 0)
            for row in rows { out[row] = (run, key) }
        }
        return out
    }

    func buildSections() -> [FeedSection] {
        var out: [FeedSection] = []
        var current = FeedSection()
        var lastDay: DateComponents?
        var lastKey: ConversationKey?
        var lastSender: Int?
        var lastTimestamp = 0
        for message in model.messages {
            let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp))
            let day = Calendar.current.dateComponents([.year, .month, .day], from: date)
            if day != lastDay {
                // Ends the previous section, above the next one's header.
                current.items.append(.daySeparator(daySeparatorLabel(for: date)))
                lastDay = day
                lastSender = nil
            }
            if headerMode != .hidden,
               let key = Unreads.conversationKey(for: message, selfUserId: store.selfUserId),
               key != lastKey {
                if current.headerKey != nil || !current.items.isEmpty {
                    out.append(current)
                }
                current = FeedSection(headerKey: key, headerFirstMessageId: message.id)
                lastKey = key
                lastSender = nil
            }
            if message.id == model.firstUnreadMarkerId {
                current.items.append(.unreadMarker)
                lastSender = nil  // The run restarts under the marker.
            }
            let showHeader = message.senderId != lastSender || message.timestamp - lastTimestamp > 300
            current.items.append(.message(message, showHeader: showHeader))
            lastSender = message.senderId
            lastTimestamp = message.timestamp
        }
        if current.headerKey != nil || !current.items.isEmpty {
            out.append(current)
        }
        return out
    }

    /// Empty enough to replace the transcript with a centered placeholder
    /// (a typing indicator still counts as content). Typing is consulted
    /// only for an empty window, so typists don't re-render a full feed.
    var isEmptyFeed: Bool {
        model.messages.isEmpty && outboxMessages.isEmpty
            && TypingIndicatorRow.typistNames(store: store, narrow: model.narrow).isEmpty
    }

    /// Everywhere but a topic or DM transcript, a row's message is shown
    /// away from its own conversation: the context menu offers a jump to
    /// the message there.
    var offersConversationJump: Bool {
        switch model.narrow {
        case .topic, .dm: false
        default: true
        }
    }

    var body: some View {
        let _ = PerfLog.render("FeedList")
        let _ = PerfLog.mark(isEmptyFeed ? "Feed body (empty)" : "Feed body (messages)")
        Group {
            if isEmptyFeed {
                // Outside the bottom-anchored scroll view, so it centers in
                // the full height instead of hugging the bottom.
                ContentUnavailableView("No Messages", systemImage: "bubble")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                feedScrollView
                    .onAppear {
                        if PerfLog.enabled {
                            scroller.trace = { print("perf scroll: \($0)") }
                        }
                        scroller.onLayout = {
                            pinnedHeader.update(
                                rows: scroller.rows, viewportHeight: scroller.viewportHeight
                            ) { sectionsMemo.runs[$0]?.run }
                        }
                        // Warm-reopen marker re-aim, deferred out of init:
                        // place the NEW marker at the first unread that
                        // arrived while parked, where the open is headed.
                        if let reaimId = pendingMarkerReaim {
                            pendingMarkerReaim = nil
                            model.reaimUnreadMarker(to: reaimId)
                        }
                        // The link's flash fades after a beat. A target
                        // this window doesn't hold (a failed anchored
                        // fetch) must not leave the highlight stuck
                        // either: it gates the re-aims.
                        if let highlight = keys.highlightMessageId {
                            let loaded = model.messages.contains { $0.id == highlight }
                            scheduleHighlightClear(after: loaded ? .seconds(2) : .seconds(8))
                        }
                    }
                    // Same-conversation message links scroll live. An
                    // unloaded target is being refetched around it
                    // (KeyboardRouter.aimMessageLink) — a new model, so a
                    // new feed, which opens on it; the flash still fades,
                    // later — a stuck highlight would disable the return
                    // and offline re-aims.
                    .onChange(of: keys.highlightMessageId) { _, newId in
                        guard let newId else { return }
                        guard model.messages.contains(where: { $0.id == newId }) else {
                            scheduleHighlightClear(after: .seconds(8))
                            return
                        }
                        scroller.place(.message(newId))
                        scheduleHighlightClear()
                    }
                    // Selection follows into view — but only when the row
                    // isn't already (near-)fully visible, so clicks and
                    // on-screen moves don't jolt. Observed in a modifier
                    // of its own, so the feed body never depends on the
                    // selection.
                    .modifier(SelectionFollow { id, previous in
                        guard model.messages.contains(where: { $0.id == id }) else { return }
                        // A reveal request has no previous selection:
                        // direction from where the row sits relative to
                        // the realized rows.
                        let previous = previous ?? scroller.rows.keys.min()
                            .flatMap { id < $0 ? $0 : nil }
                        scroller.reveal(
                            id, movingUp: previous.map { id < $0 } ?? false,
                            fromPointer: keys.pointerSelectedId == id
                        ) {
                            // Anchor reveals stand while the anchor does;
                            // tip reveals (⇧ extension) while the tip does.
                            keys.selectedMessageId == id || keys.extensionTip == id
                        }
                    })
                    // The offline preview committed the opening anchor
                    // before the server answered (cold launches render the
                    // cached transcript instantly, and a cache written
                    // before the newest arrivals reads fully-read, so the
                    // preview parks at the bottom). When the server's
                    // answer then places the first unread elsewhere, open
                    // again there — but only while the reader hasn't
                    // touched the feed.
                    .onChange(of: model.isOfflineFallback) { wasFallback, isFallback in
                        guard wasFallback, !isFallback, model.fetchError == nil,
                              !scroller.readerHasScrolled, !openedOnParkedRow,
                              keys.highlightMessageId == nil,
                              keys.selectedMessageId == nil,
                              model.firstUnreadMarkerId != openingMarkerId
                        else { return }
                        // Rows the swept-away viewport grazed were never
                        // actually seen — they must not flush as read.
                        pendingReads.flushTask?.cancel()
                        pendingReads.ids = []
                        openingMarkerId = model.firstUnreadMarkerId
                        // No marker: the preview anchored at a cached one
                        // the server has since cleared (read elsewhere),
                        // and the true open is the end.
                        scroller.place(model.firstUnreadMarkerId.map { .marker(row: $0) } ?? .end)
                    }
                    // Where no compose bar sits below it, the feed's
                    // corner is the window's (the display's on iPhone):
                    // the button rises clear of its curve, keeping the
                    // compose pill's 12pt trailing line.
                    .cornerAdaptiveOverlay(
                        alignment: .bottomTrailing, padding: 12, axis: .vertical
                    ) {
                        if !scroller.nearBottom || !model.haveNewest {
                            Button {
                                if model.haveNewest {
                                    scroller.place(.end)
                                } else {
                                    Task {
                                        await model.jumpToNewest()
                                        scroller.place(.end)
                                    }
                                }
                            } label: {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 26))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(.tint)
                                    .background(.bar, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .help("Jump to latest messages")
                            .accessibilityLabel("Jump to latest messages")
                        }
                    }
                    .onChange(of: outboxMessages.count) { old, new in
                        // A send targeting this narrow always reveals
                        // itself, wherever the reader is — only arrivals
                        // from others wait for the end.
                        guard new > old else { return }
                        ownSendRevealPending = true
                        guard !model.haveNewest else {
                            scroller.place(.end)
                            return
                        }
                        // Viewing history: jump to the newest messages so
                        // the send is visible. Retried — the echo consumes
                        // the outbox row, so a failed jump would otherwise
                        // leave the sent message invisible in the pending
                        // buffer with nothing else to surface it.
                        Task {
                            for delay in [0, 2, 5] {
                                if delay > 0 {
                                    try? await Task.sleep(for: .seconds(delay))
                                }
                                if !model.haveNewest {
                                    await model.jumpToNewest()
                                }
                                if model.haveNewest {
                                    scroller.place(.end)
                                    return
                                }
                            }
                        }
                    }
                    .onChange(of: model.messages.last?.id) { oldLastId, newLastId in
                        guard newLastId != nil else { return }
                        if ownSendRevealPending,
                           model.messages.last?.senderId == store.selfUserId {
                            // The echo of a send from this feed.
                            ownSendRevealPending = !outboxMessages.isEmpty
                            scroller.place(.end)
                        } else {
                            scroller.followArrival()
                        }
                        noteArrivals(after: oldLastId)
                    }
                    // Back at the end: arrivals scrolled past are seen now.
                    .onChange(of: scroller.nearBottom) { _, nearBottom in
                        if nearBottom { flushArrivalReads() }
                    }
                    .task {
                        await runAutoScrollIfRequested()
                    }
            }
        }
        .onChange(of: automaticReads) { _, enabled in
            guard !enabled else { return }
            pendingReads.flushTask?.cancel()
            pendingReads.ids.removeAll()
            arrivalReads.ids.removeAll()
        }
        .environment(quickLook)
        .quickLookPreview(Bindable(quickLook).selection, in: quickLook.items)
        .onChange(of: quickLook.selection) { _, selection in
            if selection != nil {
                QuickLookNavigationTip().invalidate(reason: .actionPerformed)
            }
        }
        .onAppear {
            keys.activeFeed = model
            keys.readMarkingPaused = false
            // An inline edit left open in another conversation would keep
            // single-key navigation silenced.
            if let editing = keys.editingMessageId,
               !model.messages.contains(where: { $0.id == editing }) {
                keys.endInlineEdit()
            }
            // A selection carried over from another conversation would make
            // the first arrow press jump to the newest message.
            if let selected = keys.selectedMessageId,
               !model.messages.contains(where: { $0.id == selected }) {
                keys.selectedMessageId = nil
                keys.clearMediaSelection()
            } else if !keys.selectedMessageIds.allSatisfy({ id in
                model.messages.contains { $0.id == id }
            }) {
                // Extended members that aren't in this feed collapse the
                // selection back to its anchor.
                keys.collapseSelectionToAnchor()
            }
            quickLook.orderedNodes = { orderedImageNodes() }
            keys.attachmentList = { messageId in
                guard let message = model.messages.first(where: { $0.id == messageId }),
                      MessageWidget.parse(message) == nil
                else { return [] }
                return MessageAttachment.list(in: cache.content(for: message))
            }
            keys.presentAttachments = { attachments, focusIndex in
                Task {
                    await quickLook.present(
                        paths: attachments.map(\.path), focusIndex: focusIndex,
                        connection: store.connection)
                }
            }
        }
        .onDisappear {
            if keys.activeFeed === model {
                keys.activeFeed = nil
                keys.endInlineEdit()
                keys.selectedMessageId = nil
                keys.clearMediaSelection()
                keys.attachmentList = nil
                keys.presentAttachments = nil
            }
        }
    }

    @ViewBuilder
    func feedRow(_ item: Item) -> some View {
        switch item {
        case .daySeparator(let label):
            // Web-style: a rule from the left edge up to the date, date on
            // the right in small caps.
            HStack(spacing: 8) {
                Rectangle()
                    .fill(.quaternary)
                    .frame(height: 1)
                Text(label)
                    .font(.body.weight(.semibold).smallCaps())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 10)
        case .unreadMarker:
            HStack(spacing: 8) {
                Rectangle()
                    .fill(.red.opacity(0.45))
                    .frame(height: 1)
                Text("NEW")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.red)
            }
            .padding(.vertical, 6)
        case .message(let message, let showHeader):
            // Rows read selection and highlight themselves: as arguments
            // here, every arrow key re-rendered the whole feed.
            MessageRow(
                store: store, message: message,
                showHeader: showHeader, cache: cache,
                useMatchHighlights: useMatchHighlights,
                showsConversationJump: showsConversationJump,
                offersConversationJump: offersConversationJump)
                .feedRow(message.id, scroller: scroller)
        }
    }

    /// Every image in the transcript, in message order — the Quick Look
    /// session's navigation set.
    func orderedImageNodes() -> [ImageNode] {
        var nodes: [ImageNode] = []
        for message in model.messages {
            for block in cache.content(for: message).blocks {
                switch block {
                case .image(let node):
                    nodes.append(node)
                case .imageGallery(let gallery):
                    nodes.append(contentsOf: gallery)
                default:
                    break
                }
            }
        }
        return nodes
    }

    var feedScrollView: some View {
        ScrollView {
            // No pinned views: see `FeedPinnedHeader`.
            LazyVStack(alignment: .leading, spacing: 0) {
                // (Every child of the stack carries an id: one without, at
                // the scroll anchor, leaves the position binding nothing
                // to hold.)
                if !model.haveOldest && !model.messages.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .onAppear {
                            Task { await model.fetchOlder() }
                        }
                        .id("feed-older")
                }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { item in
                            feedRow(item)
                        }
                    } header: {
                        if let key = section.headerKey,
                           let firstMessageId = section.headerFirstMessageId {
                            FeedRunHeader(pinned: pinnedHeader, firstRow: firstMessageId) {
                                conversationHeader(key)
                            }
                            .id("hdr-\(firstMessageId)")
                        }
                    }
                }
                if !model.haveNewest && !model.messages.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .onAppear {
                            Task { await model.fetchNewer() }
                        }
                        .id("feed-newer")
                }
                // Unconditionally — a pending send must never be invisible.
                // Mid-history the rows sit below the paging spinner until
                // the send-triggered jump lands the real window.
                ForEach(outboxMessages) { outboxMessage in
                    OutboxRow(store: store, message: outboxMessage)
                        .id("out-\(outboxMessage.id)")
                }
                // Its own view: typing changes re-render just this row.
                TypingIndicatorRow(store: store, narrow: model.narrow)
                    .id("feed-typing")
                if !automaticReads && !ScreenshotMode.isOn && !model.messages.isEmpty {
                    manualReadButton
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                        .id("feed-mark-read")
                }
                // The sentinel at the very end of the stack — below the
                // last message and all footer controls — so "the
                // end" really is the end. Doubles as the feed's bottom
                // breathing room (in place of stack padding, which the
                // scroll anchor couldn't reach).
                Color.clear
                    .frame(height: 12)
                    .feedEnd(scroller: scroller)
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            // Hover, cursor rects, and clicks pause while scrolling.
            // Content only — the scroll view itself still receives
            // wheel/trackpad events, and the jump-to-bottom overlay
            // (outside the content) stays clickable.
            .allowsHitTesting(!scroller.pausesHitTesting)
        }
        // Clicking or tapping empty feed space (not on a message) drops
        // the selection, like Escape — rows and interactive content
        // consume their own taps first, so only misses land here.
        .onTapGesture {
            guard keys.selectedMessageId != nil || keys.selectedMediaId != nil else { return }
            keys.selectedMessageId = nil
            keys.clearMediaSelection()
        }
        // Read-marking feeds need actual viewport visibility, not lazy-
        // stack realization. Observe the scroll target IDs once at the
        // container instead of installing a visibility observer on every
        // message row. Transcripts that mark the whole conversation read
        // install no visibility tracking at all.
        .modifier(VisibleMessageTargets(
            enabled: marksReadOnView,
            action: { identifiers in noteSeen(identifiers) },
            onReaderAway: { readerWentAway() },
            onReaderReturn: { readerReturned() }))
        // Transcripts: arrivals mark read only with someone there to see.
        .modifier(ArrivalPresence(enabled: marksArrivalsRead) { isPresent in
            arrivalReads.readerPresent = isPresent
            flushArrivalReads()
        })
        .modifier(FeedScrolling(scroller: scroller))
        .overlay(alignment: .top) {
            FeedFloatingHeader(pinned: pinnedHeader) { firstRow in
                if let key = sectionsMemo.runs[firstRow]?.key {
                    // Inset as the stack is, so it sits exactly over its
                    // run's own header.
                    conversationHeader(key)
                        .padding(.horizontal, 16)
                }
            }
        }
    }

    func conversationHeader(_ key: ConversationKey) -> some View {
        ConversationHeaderRow(
            store: store, conversationKey: key,
            includeChannel: headerMode == .channelAndTopic,
            onTap: onHeaderTap)
    }

    /// The open put a parked row back, rather than landing on the NEW
    /// marker or the end.
    var openedOnParkedRow: Bool {
        if case .parked = scroller.opening { true } else { false }
    }

    /// The message-link flash fades after a beat.
    func scheduleHighlightClear(after delay: Duration = .seconds(2)) {
        guard let target = keys.highlightMessageId else { return }
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            if keys.highlightMessageId == target {
                withAnimation(.easeOut(duration: 0.6)) {
                    keys.highlightMessageId = nil
                }
            }
        }
    }
}

/// Follows the keyboard selection into view: the anchor, the ⇧-extension
/// tip, and explicit reveal requests (an action posted to the selected
/// row). Its own modifier so only it — not the feed — observes selection.
private struct SelectionFollow: ViewModifier {
    /// (message to reveal, the previous one — direction)
    let reveal: (Int, Int?) -> Void

    @Environment(KeyboardRouter.self) private var keys

    func body(content: Content) -> some View {
        content
            .onChange(of: keys.selectedMessageId) { old, new in
                if let new { reveal(new, old) }
            }
            // ⇧↓/⇧↑ range extension moves the tip, not the anchor.
            .onChange(of: keys.extensionTip) { old, new in
                if let new { reveal(new, old) }
            }
            .onChange(of: keys.revealSelectionNonce) {
                if let id = keys.selectedMessageId { reveal(id, nil) }
            }
    }
}

/// "Ada is typing…" under the last message, for topic and DM narrows.
private struct TypingIndicatorRow: View {
    let store: PerAccountStore
    let narrow: Narrow

    /// Names of people typing in this exact conversation.
    static func typistNames(store: PerAccountStore, narrow: Narrow) -> [String] {
        let key: ConversationKey
        switch narrow {
        case .topic(let streamId, let topic):
            key = .topic(streamId: streamId, topic: topic)
        case .dm(let userIds):
            key = Unreads.dmKey(participantIds: userIds, selfUserId: store.selfUserId)
        default:
            return []
        }
        return store.typing.typistIds(in: key)
            .compactMap { store.users[$0]?.fullName }
    }

    var body: some View {
        let names = Self.typistNames(store: store, narrow: narrow)
        if !names.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "ellipsis.bubble")
                    .foregroundStyle(.secondary)
                Text("\(names.joined(separator: ", ")) \(names.count == 1 ? "is" : "are") typing…")
                    .italic()
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.vertical, 6)
            .padding(.leading, 42)
        }
    }
}
