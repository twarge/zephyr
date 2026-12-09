#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI
import TipKit
import ZulipAPI
import ZulipDemo
import ZulipModel

/// Launch arguments that put Zephyr in a known state for screenshots, as
/// `Scripts/screenshots.sh` takes them. Without `-ScreenshotMode YES`
/// nothing here changes anything.
///
///     -ScreenshotMode YES        the demo organization (ZulipDemo's Skylark
///                                Weather) instead of your accounts; no
///                                tips, notification prompt, Keychain,
///                                iCloud or App Group; nothing marked read
///     -ScreenshotNow 2026-11-17T09:41:00-05:00
///                                the frozen clock (default: the demo's own)
///     -ScreenshotView combined   what the window opens on: sidebar (nothing
///                                selected), combined, channels, topic,
///                                search (results, with a recent search) or
///                                filter (the search field typing, over All
///                                Channels)
///     -ScreenshotWindow 1100x740 (macOS) the window's size, in points
///     -ScreenshotAppearance dark (macOS) light | dark, whatever the system's
///
/// Each is a launch argument, so it lasts for that run only and is never
/// saved: the argument domain sits above the app's own settings.
enum ScreenshotMode {
    private static var defaults: UserDefaults { .standard }

    nonisolated static let isOn = UserDefaults.standard.bool(forKey: "ScreenshotMode")

    /// The frozen "now": day labels, relative times and the demo's message
    /// times all hang from it.
    nonisolated static let now: Date? = {
        guard isOn else { return nil }
        if let text = UserDefaults.standard.string(forKey: "ScreenshotNow"),
           let date = ISO8601DateFormatter().date(from: text) {
            return date
        }
        return DemoRealm.referenceDate
    }()

    /// The shot's screen, from `-ScreenshotView`.
    enum Screen: String {
        case sidebar, combined, channels, topic, search, filter
    }

    static var view: Screen {
        isOn ? defaults.string(forKey: "ScreenshotView").flatMap(Screen.init) ?? .sidebar : .sidebar
    }

    private static var searchQuery: SearchQuery {
        SearchQuery(tokens: [], text: DemoRealm.searchTerm)
    }

    /// What the window shows once it's up.
    static var destination: Destination? {
        switch view {
        case .sidebar: nil
        case .combined: .combinedFeed
        case .channels, .filter: .allChannels
        case .topic:
            .conversation(.topic(
                streamId: DemoRealm.featuredTopic.channel, topic: DemoRealm.featuredTopic.topic))
        case .search: .search(searchQuery)
        }
    }

    /// The sidebar's Recent Searches.
    static var recentSearches: [SearchQuery] {
        view == .search ? [searchQuery] : []
    }

    /// Called first thing as the app starts.
    @MainActor
    static func start() {
        guard isOn else { return }
        // Message times read the same wherever the screenshots are taken.
        // TZ reaches TimeZone.current and Date.formatted() too, which
        // NSTimeZone.default alone does not.
        setenv("TZ", DemoRealm.referenceTimeZone.identifier, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = DemoRealm.referenceTimeZone
        Tips.hideAllTipsForTesting()
        #if os(macOS)
        // NSApp may not exist yet in App.init: set the look once it does.
        let look: NSAppearance.Name? = switch defaults.string(forKey: "ScreenshotAppearance") {
        case "dark": .darkAqua
        case "light": .aqua
        default: nil
        }
        if let look {
            NotificationCenter.default.addObserver(
                forName: NSApplication.willFinishLaunchingNotification,
                object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { NSApp.appearance = NSAppearance(named: look) }
            }
        }
        #endif
    }

    /// The demo organization's store: in memory, served by ZulipDemo, so
    /// nothing is read from or written to your accounts, the Keychain or
    /// disk.
    @MainActor
    static func makeGlobalStore() -> GlobalStore {
        let accounts = InMemoryAccountsStore()
        try? accounts.save([Account(
            id: DemoRealm.accountId, realmURL: DemoRealm.realmURL, email: DemoRealm.selfEmail,
            userId: DemoRealm.selfUserId, realmName: DemoRealm.realmName)])
        let credentials = InMemoryCredentialStore()
        try? credentials.setAPIKey("demo", realmURL: DemoRealm.realmURL, email: DemoRealm.selfEmail)
        return try! GlobalStore(
            accountsStore: accounts, credentials: credentials,
            transport: DemoRealm.transport(
                now: now ?? DemoRealm.referenceDate, timeZone: DemoRealm.referenceTimeZone),
            enablePresencePings: false, persistsToDisk: false)
    }

    // MARK: Pictures

    @MainActor private static var pictures: [String: PlatformImage] = [:]

    @MainActor
    private static func picture(_ key: String, _ data: () -> Data?) -> PlatformImage? {
        if let cached = pictures[key] { return cached }
        guard let data = data(), let image = PlatformImage(data: data) else { return nil }
        pictures[key] = image
        return image
    }

    /// A demo person's generated avatar.
    @MainActor
    static func avatar(for userId: Int) -> PlatformImage? {
        guard isOn else { return nil }
        return picture("avatar-\(userId)") { DemoRealm.avatarPNG(userId: userId) }
    }

    /// The demo organization's icon.
    @MainActor
    static var realmIcon: PlatformImage? {
        guard isOn else { return nil }
        return picture("realm-icon") { DemoRealm.realmIconPNG }
    }

    // MARK: The shot's state

    /// Opens the shot's screen once the window is up: the selection goes
    /// through the same path as a click, so an iPhone pushes to it.
    @MainActor
    static func apply(
        selection: Binding<Destination?>, search: SidebarSearchModel, keys: KeyboardRouter
    ) {
        guard isOn else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if let destination { selection.wrappedValue = destination }
            guard view == .filter else { return }
            search.filterText = DemoRealm.searchTerm
            search.loadAllTopicsIfNeeded()
            try? await Task.sleep(for: .seconds(1))
            #if os(iOS)
            keys.focusSearch?()
            await hideKeyboard()
            #endif
        }
    }

    #if os(iOS)
    /// The search field keeps its focus (and its suggestions) without the
    /// software keyboard, as with a hardware keyboard attached: an empty
    /// input view, and no shortcuts bar.
    @MainActor
    private static func hideKeyboard() async {
        for _ in 0..<20 {
            let fields = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .flatMap { textFields(in: $0) }
            if let field = fields.first(where: \.isFirstResponder) {
                field.inputView = UIView(frame: .zero)
                field.inputAssistantItem.leadingBarButtonGroups = []
                field.inputAssistantItem.trailingBarButtonGroups = []
                field.reloadInputViews()
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private static func textFields(in view: UIView) -> [UITextField] {
        (view as? UITextField).map { [$0] } ?? view.subviews.flatMap { textFields(in: $0) }
    }
    #endif

    #if os(macOS)
    /// The window size the screenshot wants, from `-ScreenshotWindow WxH`.
    static var windowSize: CGSize? {
        guard isOn, let text = defaults.string(forKey: "ScreenshotWindow") else { return nil }
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    #endif
}

/// The time for anything the reader sees — day labels and "5 minutes
/// ago" — which screenshot mode freezes.
nonisolated enum AppClock {
    static var now: Date { ScreenshotMode.now ?? .now }

    /// "Yesterday", "3 hours ago": relative to `now`.
    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// A live "3 min" for a SwiftUI view, or the frozen clock's in screenshots.
func relativeTime(_ date: Date) -> Text {
    ScreenshotMode.isOn ? Text(AppClock.relative(date)) : Text(date, style: .relative)
}

extension View {
    /// In screenshot mode the sidebar sits beside the content rather than
    /// over it, as on a wide iPad.
    @ViewBuilder
    func screenshotSplitStyle() -> some View {
        if ScreenshotMode.isOn {
            navigationSplitViewStyle(.balanced)
        } else {
            self
        }
    }

    /// Sizes and places the window for a screenshot, and brings the app to
    /// the front so the window draws as the active one. Nothing otherwise.
    @ViewBuilder
    func screenshotWindow() -> some View {
        #if os(macOS)
        if let size = ScreenshotMode.windowSize {
            background(ScreenshotWindowSizer(size: size))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
private struct ScreenshotWindowSizer: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSView { SizingView(size: size) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class SizingView: NSView {
        let size: CGSize

        init(size: CGSize) {
            self.size = size
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // After SwiftUI has given the window its own size.
            DispatchQueue.main.async { [size] in
                let visible = window.screen?.visibleFrame ?? .zero
                window.isRestorable = false
                window.setFrame(
                    NSRect(x: visible.minX + 40, y: visible.maxY - size.height - 40,
                           width: size.width, height: size.height),
                    display: true)
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}
#endif
