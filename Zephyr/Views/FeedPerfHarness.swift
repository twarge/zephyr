import SwiftUI
import ZulipModel

/// The feed's scroll perf harness (`make perf` plus `-perfAutoScroll YES`).
extension MessageFeedList {
    /// One auto-scroll pass per launch, no matter how many feeds open.
    @MainActor static var didRunAutoScroll = false

    /// Perf harness (`make perf` plus `-perfAutoScroll YES`): drives a fast
    /// upward scroll through history and back down to the bottom, so probe
    /// numbers are repeatable without hand-scrolling. Paging kicks in the
    /// same way it does for a real fling (the top loader realizes as the
    /// viewport reaches it). No-op unless both flags are set.
    func runAutoScrollIfRequested() async {
        guard PerfLog.enabled,
              UserDefaults.standard.bool(forKey: "perfAutoScroll"),
              case .channel = model.narrow,  // The harness's own target.
              !Self.didRunAutoScroll
        else { return }
        Self.didRunAutoScroll = true
        // Wait out the initial server fetch — paging is blocked behind
        // isFetching, and the offline preview's window is not the real one.
        for _ in 0..<80 {
            if model.didInitialFetch, !model.isFetching { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        try? await Task.sleep(for: .seconds(2))
        // The harness drives the scroll view directly, as a fling would —
        // not through the scroller's placements, which are what it
        // measures around.
        guard let proxy = scroller.proxy else { return }
        // A perf pass must not touch server state: cross-conversation
        // feeds mark rows read as they scroll into view. (The next feed's
        // onAppear unpauses, so this only covers the harness itself.)
        keys.readMarkingPaused = true
        print(
            "perf autoscroll: begin narrow=\(model.narrow) "
                + "messages=\(model.messages.count) haveOldest=\(model.haveOldest) "
                + "offline=\(model.isOfflineFallback)")
        // Fill the window to its cap up front (the loader row's onAppear
        // does not re-fire under programmatic sweeps), so the sweeps
        // traverse the largest window the channel supports.
        var lastCount = -1
        while model.messages.count < 590, !model.haveOldest,
              model.messages.count != lastCount {
            lastCount = model.messages.count
            await model.fetchOlder()
        }
        print(
            "perf autoscroll: window filled, messages=\(model.messages.count) "
                + "haveOldest=\(model.haveOldest) "
                + "error=\(model.fetchError.map { String(describing: $0) } ?? "none")")
        // Upward in continuous sweeps: ~45 rows over 1.4 s each, so rows
        // cross the scroll anchor continuously, like a real fling. Keeps
        // going while older history pages in, until the window is full
        // (the 600 cap) or history runs out.
        var cursor = model.messages.last?.id
        for sweep in 0..<24 {
            guard !Task.isCancelled, let id = cursor, !model.messages.isEmpty
            else { break }
            let index = model.messages.firstIndex { $0.id == id }
                ?? model.messages.count / 2  // Cursor row trimmed away.
            let nextIndex = max(0, index - 45)
            let next = model.messages[nextIndex].id
            withAnimation(.linear(duration: 1.4)) {
                // At the very top, land the first row at the viewport
                // bottom instead: the older-history loader sits above it
                // and must come on screen to realize and page.
                proxy.scrollTo(
                    "msg-\(next)", anchor: nextIndex == 0 ? .bottom : .top)
            }
            cursor = next
            try? await Task.sleep(for: .milliseconds(1500))
            if nextIndex == 0 {
                if model.haveOldest || model.messages.count >= 590 {
                    print("perf autoscroll: top of window at sweep \(sweep), messages=\(model.messages.count)")
                    break
                }
                // At the top edge while more history pages in.
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
        print("perf autoscroll: up leg done, messages=\(model.messages.count)")
        // Downward: same sweeps back to the newest message (paging newer
        // again if the window trimmed the bottom away).
        for _ in 0..<24 {
            guard !Task.isCancelled, let id = cursor, !model.messages.isEmpty
            else { break }
            let index = model.messages.firstIndex { $0.id == id }
                ?? model.messages.count / 2
            let nextIndex = min(model.messages.count - 1, index + 45)
            let next = model.messages[nextIndex].id
            withAnimation(.linear(duration: 1.4)) {
                proxy.scrollTo("msg-\(next)", anchor: .bottom)
            }
            cursor = next
            try? await Task.sleep(for: .milliseconds(1500))
            if nextIndex == model.messages.count - 1, model.haveNewest {
                break
            }
        }
        proxy.scrollTo(FeedScroller.endId, anchor: .bottom)
        print("perf autoscroll: done, messages=\(model.messages.count)")
    }
}
