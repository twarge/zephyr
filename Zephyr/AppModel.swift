#if canImport(AppKit)
import AppKit
#endif
import Foundation
import Observation
import SwiftUI
import TipKit
import ZulipAPI
import ZulipModel

/// Markdown formatting actions from the Format menu, routed to the
/// key window's compose bar.
enum ComposeFormat {
    case bold
    case italic
    case link
    case strikethrough
    case code
    case quote
    case spoiler
    /// The list item(s) at the caret, a level in or out — what ⌘] / ⌘[
    /// do there (see HistoryStep).
    case indentList
    case outdentList
}

/// A Go → Back / Forward request: -1 back, +1 forward. `byKey` marks the
/// ⌘[ / ⌘] keys rather than a pick from the menu: in a compose editor
/// whose caret is in a list item, the keys outdent and indent it instead
/// (Zulip web's list shortcuts), and a pick from the menu still navigates.
struct HistoryStep: Equatable {
    var delta: Int
    var byKey: Bool

    /// The menu item's request. On macOS the event being handled tells
    /// the keys from a pick (the key equivalent fires inside its keyDown);
    /// iPadOS can't tell, so there a pick from the menu bar counts as the
    /// keys.
    static func fromMenu(_ delta: Int) -> HistoryStep {
        #if os(macOS)
        let event = NSApp.currentEvent
        let byKey = event?.type == .keyDown && event?.modifierFlags.contains(.command) == true
        #else
        let byKey = true
        #endif
        return HistoryStep(delta: delta, byKey: byKey)
    }
}

/// A menu-bar command routed to the key window (MainSplitView consumes).
enum AppCommand: Equatable {
    case navigate(Destination)
    case reply
    case replyQuoting
    case editMessage
    case toggleStar
    case toggleLinkPreviews
    case copyReference
    case translate
    case moveToTopic
    case forward
    case markUnreadFromHere
    case markConversationRead
    case find
    case reload
    case shortcutsHelp
    /// macOS File menu: save the selected attachment (or message text)
    /// via a save panel.
    case exportSelected
}

/// A navigation request (notification click, cross-realm message link),
/// scoped to its account: the key window hops servers first if it shows a
/// different one. `near` is the message to land on, when there is one.
struct PendingDestination: Equatable {
    var account: Account.ID
    var destination: Destination
    var near: Int? = nil
}

/// The conversation being read in some window; banners for it are
/// suppressed while the app is active.
struct ActiveConversation: Equatable {
    var account: Account.ID
    var key: ConversationKey
}

/// The channel feed being read in some window; its new messages play the
/// quieter message sound while the app is active.
struct ActiveChannel: Equatable {
    var account: Account.ID
    var streamId: Int
}

/// App-level state: owns the GlobalStore (real backends: accounts file +
/// Keychain), the launch/login phase, and notification routing.
@MainActor
@Observable
final class AppModel {
    enum Phase {
        case launching
        case needsAccount
        case loading
        /// At least one account is up; the payload is only the launch
        /// account (each window picks its own server). Resolve stores via
        /// `global.stores[id]` at render time — the GlobalStore replaces
        /// them on event-queue rebuild.
        case ready(Account.ID)
        case failed(String)

        var needsAccount: Bool {
            if case .needsAccount = self { true } else { false }
        }
    }

    private(set) var phase: Phase = .launching
    let global: GlobalStore
    private var connectivity: ConnectivityMonitor?

    /// In-process App Intents (Shortcuts, Siri, Focus filters) resolve app
    /// state through here; set once at launch.
    static private(set) weak var shared: AppModel?

    /// Set by MainSplitView; used to suppress banners for the conversation
    /// being read.
    var activeConversation: ActiveConversation?
    /// Set by MainSplitView; its messages sound while it's being read.
    var activeChannel: ActiveChannel?
    /// Set by notification clicks; the key window consumes it as navigation
    /// (switching servers first if needed).
    var pendingDestination: PendingDestination?
    #if os(macOS)
    /// Every account window (main and detached), registered as it appears.
    /// A standalone message window has no feed of its own to navigate: it
    /// hands its destination to the frontmost of these.
    @ObservationIgnored private let accountWindows = NSHashTable<NSWindow>.weakObjects()

    func registerAccountWindow(_ window: NSWindow) {
        accountWindows.add(window)
    }

    var frontmostAccountWindow: NSWindow? {
        NSApp.orderedWindows.first { accountWindows.contains($0) }
    }
    #endif
    /// Set after adding an account: the first window to see the request
    /// switches to it.
    var pendingAccountFocus: Account.ID?
    /// Set by File → New Conversation (⌘N); MainSplitView opens the sheet.
    var pendingNewConversation = false
    /// Set by File → Open Quickly… (⌘⇧O); the key window shows the palette.
    var pendingOpenQuickly = false
    /// Go → Back (⌘[) / Forward (⌘]): the key window steps its own
    /// navigation history — or, for the keys in a compose list item,
    /// indents it.
    var pendingHistoryStep: HistoryStep?
    /// Share-extension items awaiting a compose bar: set when the user
    /// picks a destination; the next compose bar to appear seeds itself.
    var pendingComposeSeed: [ShareInbox.PendingItem]?
    /// True while some window is showing the share picker (stops a second
    /// window from offering the same inbox).
    var sharePickerActive = false
    /// Share-inbox items a compose bar is still uploading (by directory):
    /// cleared from the inbox only once their uploads finish.
    @ObservationIgnored var shareItemsUploading: Set<URL> = []
    /// Set by the Format menu; the key window's compose applies it.
    var pendingFormat: ComposeFormat?
    /// Set by menu commands (Go/Message/View/Help); the key window acts.
    var pendingCommand: AppCommand?

    private var defaultAccountId: Account.ID? {
        if case .ready(let id) = phase { return id }
        return nil
    }

    // MARK: Return-sends preference

    /// The server the compact field's Return-sends preference syncs with:
    /// the only one connected. With several, the preference is the app's.
    var returnSendsServer: PerAccountStore? {
        let enabled = global.enabledAccounts
        guard enabled.count == 1 else { return nil }
        return global.stores[enabled[0].id]
    }

    /// Keeps the app's preference in step with a server's Enter sends
    /// setting: always while it's the only server (so the preference
    /// carries on if another is added), otherwise only to seed one never
    /// set.
    private func mirrorReturnSends(from accountId: Account.ID) {
        guard let enterSends = global.stores[accountId]?.serverEnterSends else { return }
        let defaults = UserDefaults.standard
        guard global.enabledAccounts.map(\.id) == [accountId]
            || defaults.object(forKey: ComposeBar.returnSendsKey) == nil
        else { return }
        defaults.set(enterSends, forKey: ComposeBar.returnSendsKey)
    }

    init() {
        defer { Self.shared = self }
        if ScreenshotMode.isOn {
            // The demo organization, in memory: your accounts, Keychain
            // and caches are never read.
            global = ScreenshotMode.makeGlobalStore()
        } else {
            do {
                global = try GlobalStore(
                    accountsStore: try JSONFileAccountsStore.standard(),
                    credentials: KeychainCredentialStore())
            } catch {
                // Unreadable accounts file: start fresh (in-memory never throws).
                global = try! GlobalStore(
                    accountsStore: InMemoryAccountsStore(),
                    credentials: KeychainCredentialStore())
            }
        }
        global.eventObserver = { [weak self] accountId, event in
            guard let self else { return }
            if case .userSettingsUpdate = event.kind {
                self.mirrorReturnSends(from: accountId)
            }
            guard case .message(let messageEvent) = event.kind,
                  let store = self.global.stores[accountId] else { return }
            NotificationManager.shared.handleMessageEvent(
                messageEvent, accountId: accountId, store: store)
        }
        global.storeInstalledObserver = { [weak self] accountId, _ in
            self?.mirrorReturnSends(from: accountId)
        }
        // Delegate + categories must exist before any notification response
        // arrives — including one that launches the app.
        NotificationManager.shared.attach(appModel: self)
        DraftStore.shared.onLocalChange = { [weak self] account, destination, text in
            self?.draftSyncers[account]?.localEdited(destination, text: text)
        }
        global.messageRetentionDays = Self.storedRetentionDays
        // Launch starts here, not in the window's first task: the window
        // is ordered on screen with whatever RootView first renders, and
        // the main actor's next turn comes only after AppKit has built it.
        // So the cached store goes in now — with its offline history, from
        // reads the app's init started — and the window's first frame has
        // the sidebar and feed instead of a spinner. The reads have usually
        // finished by now; a giant realm's slower decode finishes on the
        // async path rather than holding the window back.
        if let launch = Self.launchAccount(in: global.enabledAccounts) {
            if let prefetch = Self.launchPrefetch, prefetch.accountId == launch.id {
                global.adopt(prefetch)
            } else {
                global.prefetchCachedSnapshot(for: launch.id)
            }
            Self.launchPrefetch = nil
            if global.installPrefetchedStore(for: launch.id, waitingUpTo: .milliseconds(120)) {
                phase = .ready(launch.id)
                PerfLog.mark("init: cached store installed")
            }
        } else {
            // No server to open: the first frame is the sign-in form, so
            // the window is made at its size rather than resized on screen.
            phase = .needsAccount
        }
        Task { await self.start() }
    }

    /// The launch's disk reads, started by the app's init — SwiftUI makes
    /// this model lazily, ~70 ms later, and the reads run meanwhile so the
    /// install above rarely waits.
    private static var launchPrefetch: LaunchPrefetch?

    static func prefetchLaunch() {
        guard let accounts = try? JSONFileAccountsStore.standard().load(),
              let account = launchAccount(in: accounts.filter(\.isEnabled))
        else { return }
        launchPrefetch = LaunchPrefetch(account: account, credentials: KeychainCredentialStore())
    }

    /// The server that was front last time, else the first.
    private static func launchAccount(in accounts: [Account]) -> Account? {
        accounts.first(where: { $0.id == AppStateStore.lastActiveAccount }) ?? accounts.first
    }

    /// Retention picker semantics: 0 means keep forever.
    static func retentionDays(forYears years: Int) -> Int? {
        years <= 0 ? nil : years * 365
    }

    /// The retention picker's stored choice, in days (nil = forever).
    static var storedRetentionDays: Int? {
        retentionDays(
            forYears: UserDefaults.standard.object(forKey: "messageRetentionYears") as? Int ?? 5)
    }

    private var launch: Task<Void, Never>?

    /// Runs the launch once; later callers (RootView's task) wait on it.
    func start() async {
        if launch == nil {
            launch = Task { await self.runLaunch() }
        }
        await launch?.value
    }

    private func runLaunch() async {
        // Screenshots stay out of the widgets' App Group.
        if !ScreenshotMode.isOn {
            UnreadMirror.shared.activate(global: global)
        }
        DetachWindowTip.appOpened.sendDonation()
        MediaFileCache.scheduleSweep()
        AvatarLoader.scheduleSweep()
        connectivity = ConnectivityMonitor { [weak self] in
            self?.networkRestored()
        }
        let accounts = global.enabledAccounts
        guard !accounts.isEmpty else {
            phase = .needsAccount
            return
        }
        // Screenshots never ask for notification permission.
        if !ScreenshotMode.isOn {
            NotificationManager.shared.setup(appModel: self)
        }
        let active = Self.launchAccount(in: accounts) ?? accounts[0]
        DraftStore.shared.migrateLegacy(to: active.id)
        await load(accountId: active.id)
        // Connect the other servers in the background so their notifications
        // and badge counts stay live while not front.
        for account in accounts where account.id != active.id {
            Task {
                _ = try? await global.perAccountStore(for: account.id)
                await global.stores[account.id]?.seedConversations()
                self.ensureDraftSync(account.id)
            }
        }
    }

    // MARK: Server draft sync

    private var draftSyncers: [Account.ID: DraftSyncEngine] = [:]
    private var draftSyncStores: [Account.ID: ObjectIdentifier] = [:]

    /// (Re)creates the account's draft sync engine when its live store
    /// appears or is replaced; idempotent per store instance.
    func ensureDraftSync(_ accountId: Account.ID) {
        guard global.hasLiveStore(accountId),
              let store = global.stores[accountId] else { return }
        let identity = ObjectIdentifier(store)
        guard draftSyncStores[accountId] != identity else { return }
        draftSyncStores[accountId] = identity
        draftSyncers[accountId] = DraftSyncEngine(accountId: accountId, store: store)
    }

    func load(accountId: Account.ID) async {
        if global.hasLiveStore(accountId) {
            phase = .ready(accountId)
            AppStateStore.lastActiveAccount = accountId
            return
        }
        // Warm launch: the fresh register starts FIRST (it dominates — 5s+
        // on big realms), and the cached-snapshot decode rides inside it;
        // the stale store renders as soon as the decode lands.
        let liveStore = Task { try await global.perAccountStore(for: accountId) }
        PerfLog.mark("load: register + cached decode started")
        if global.stores[accountId] != nil {
            // The cached store went in at app init.
            phase = .ready(accountId)
        } else if await global.installCachedStore(for: accountId) {
            PerfLog.mark("load: cached store installed")
            phase = .ready(accountId)
        } else {
            phase = .loading
        }
        do {
            let store = try await liveStore.value
            PerfLog.mark("load: live store installed")
            phase = .ready(accountId)
            AppStateStore.lastActiveAccount = accountId
            ensureDraftSync(accountId)
            await store.seedConversations()
        } catch {
            // Offline launch: if the cached snapshot is rendering, keep it
            // (with its "Connecting…" banner) and retry in the background
            // instead of replacing a working UI with a failure screen.
            if global.stores[accountId] != nil {
                phase = .ready(accountId)
                AppStateStore.lastActiveAccount = accountId
                scheduleReconnect(accountId)
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private var reconnecting: Set<Account.ID> = []

    private func scheduleReconnect(_ accountId: Account.ID) {
        guard !reconnecting.contains(accountId) else { return }
        reconnecting.insert(accountId)
        Task { [weak self] in
            defer { self?.reconnecting.remove(accountId) }
            while let self, !self.global.hasLiveStore(accountId),
                  self.global.enabledAccounts.contains(where: { $0.id == accountId }) {
                try? await Task.sleep(for: .seconds(15))
                if (try? await self.global.perAccountStore(for: accountId)) != nil {
                    await self.global.stores[accountId]?.seedConversations()
                    self.ensureDraftSync(accountId)
                    return
                }
            }
        }
    }

    /// Brings an account's store up for a window that wants to show it —
    /// cached snapshot first, live register after — without touching the
    /// launch phase, so other windows keep rendering.
    func ensureStore(_ accountId: Account.ID) async {
        guard !global.hasLiveStore(accountId) else { return }
        _ = await global.installCachedStore(for: accountId)
        if (try? await global.perAccountStore(for: accountId)) != nil {
            ensureDraftSync(accountId)
            await global.stores[accountId]?.seedConversations()
        } else {
            scheduleReconnect(accountId)
        }
    }

    func retry() async {
        guard let account = global.enabledAccounts.first else {
            phase = .needsAccount
            return
        }
        await load(accountId: account.id)
    }

    /// The network path came back: flush queued work on live stores, connect
    /// the rest right away (instead of waiting out the 15s reconnect loop),
    /// and leave any failure screen.
    private func networkRestored() {
        if case .failed = phase {
            Task { await self.retry() }
        }
        // Wake sleeping event loops right away — their reconnect clears the
        // recovering state and re-flushes; without this they'd sleep out
        // the rest of their retry backoff first.
        global.kickEventStreams()
        for account in global.enabledAccounts {
            if global.hasLiveStore(account.id) {
                global.stores[account.id]?.flushPending()
            } else {
                Task { [weak self] in
                    guard let self else { return }
                    if (try? await self.global.perAccountStore(for: account.id)) != nil {
                        await self.global.stores[account.id]?.seedConversations()
                        self.ensureDraftSync(account.id)
                    }
                }
            }
        }
    }

    /// Belt-and-suspenders for the debounced message-cache and draft
    /// writes: called on backgrounding and at quit.
    func persistCaches() {
        // Debounced compose drafts too: the last words typed before quit.
        DraftStore.shared.flushPendingSaves()
        for store in global.stores.values {
            store.persistMessageCache(synchronously: true)
        }
    }

    private var backgroundLinger: (@MainActor () -> Void)?

    /// On iOS, backgrounding freezes the event stream immediately; a finite
    /// background-task assertion keeps it polling (~30s), so last-moment
    /// messages still produce notifications. No-op on macOS.
    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            backgroundLinger?()
            backgroundLinger = nil
        default:
            if backgroundLinger == nil {
                backgroundLinger = BackgroundActivity.begin("background-linger")
            }
            persistCaches()
        }
    }

    /// Called by LoginView with a validated API key. During launch/login it
    /// drives the phase; afterwards it only connects the account and asks a
    /// window to reveal it.
    func addAccount(realm: URL, email: String, apiKey: String, userId: Int, realmName: String?) async {
        do {
            let account = try global.addAccount(
                realmURL: realm, email: email, apiKey: apiKey,
                userId: userId, realmName: realmName)
            NotificationManager.shared.setup(appModel: self)
            if case .ready = phase {
                await ensureStore(account.id)
                pendingAccountFocus = account.id
            } else {
                await load(accountId: account.id)
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// A signed-out account (its credentials were rejected) takes a fresh
    /// API key for the same user — the account itself, its windows and
    /// settings stay — then reconnects.
    func reauthenticate(_ accountId: Account.ID, apiKey: String) async throws {
        try global.reauthenticate(accountId, apiKey: apiKey)
        _ = try await global.perAccountStore(for: accountId)
        ensureDraftSync(accountId)
    }

    /// Signs out one account; windows showing it fall back on their own.
    func signOut(accountId: Account.ID) async {
        FeedWarmCache.shared.removeAll(for: accountId)
        try? await global.removeAccount(accountId)
        if global.accounts.isEmpty {
            phase = .needsAccount
        } else if defaultAccountId == accountId, let next = global.enabledAccounts.first {
            phase = .ready(next.id)
        }
    }

    /// The failure screen's escape hatch (no account is renderable there).
    func signOutCurrent() async {
        if let defaultAccountId {
            await signOut(accountId: defaultAccountId)
        } else {
            for account in global.accounts {
                FeedWarmCache.shared.removeAll(for: account.id)
                try? await global.removeAccount(account.id)
            }
            phase = .needsAccount
        }
    }
}
