import CryptoKit
import SwiftUI
import ZulipAPI
import ZulipContent
import ZulipModel
#if canImport(UIKit)
import UIKit
#endif

/// Memoized message-HTML parsing, keyed by id and validated against the
/// HTML itself: edits and `rendering_only` re-renders (link previews,
/// which leave the edit timestamp alone) re-parse exactly one message.
/// One cache per open transcript.
@MainActor
final class MessageContentCache {
    private struct Entry {
        /// The HTML parsed — the same string storage as the message's
        /// while unchanged, so the check is usually a pointer compare.
        var html: String
        var content: MessageContent
        /// `content` minus its link previews, built when first shown.
        var withoutPreviews: MessageContent?
    }
    private var cache: [Int: Entry] = [:]

    /// What the message displays: its parse, minus website cards and video
    /// embeds when the reader hid them (`hide_link_previews`).
    func content(for message: Message) -> MessageContent {
        let parsed = parsedContent(for: message)
        guard message.hidesLinkPreviews else { return parsed }
        if let hidden = cache[message.id]?.withoutPreviews { return hidden }
        let hidden = parsed.withoutLinkPreviews()
        cache[message.id]?.withoutPreviews = hidden
        return hidden
    }

    /// The parse as the server rendered it, link previews included.
    func parsedContent(for message: Message) -> MessageContent {
        if let hit = cache[message.id], hit.html == message.content {
            return hit.content
        }
        let parsed = ContentParser.parse(html: message.content)
        cache[message.id] = Entry(html: message.content, content: parsed)
        return parsed
    }
}

// MARK: - Avatars

/// Fetches and caches user avatars. Users with an `avatar_url` load directly
/// (public paths); others go through the authenticated `/avatar/{id}`
/// redirect via `ApiConnection.mediaSession`.
///
/// Fetched avatars persist in Caches. The media session is ephemeral, so
/// before they did every launch drew initials until each avatar's round
/// trip came back — the faces all popped in together a second after the
/// window opened. Rows now read the cached copy synchronously
/// (`cachedImage`), so a face draws on its row's first frame.
@MainActor
final class AvatarLoader {
    static let shared = AvatarLoader()
    private let cache = NSCache<NSString, PlatformImage>()
    /// Keys already found missing on disk this run, so a face still loading
    /// isn't looked up again on every render.
    private var notOnDisk: Set<String> = []
    /// Unversioned images given their one background refresh this run.
    private var refreshed: Set<String> = []
    private var inflight: [String: Task<PlatformImage?, Never>] = [:]

    nonisolated static let diskRoot = URL.cachesDirectory
        .appendingPathComponent("ZephyrAvatars.noindex", isDirectory: true)
    /// Avatars nobody has shown for this long are swept at launch.
    nonisolated private static let diskRetention: TimeInterval = 60 * 86400

    /// The memory and disk identity of a user's avatar: its URL, or the
    /// realm's `/avatar/{id}` redirect. Avatar URLs carry `?version=N`,
    /// bumped whenever the picture changes, so a cached copy of a
    /// versioned one never goes stale; the redirect is refreshed once a
    /// run.
    private func avatarKey(for userId: Int, store: PerAccountStore) -> (key: String, versioned: Bool) {
        let realm = store.connection.realmURL
        if let avatarUrl = store.users[userId]?.avatarUrl,
           let url = URL(string: avatarUrl, relativeTo: realm) {
            return (url.absoluteURL.absoluteString, avatarUrl.contains("version="))
        }
        return ("\(realm.absoluteString)|avatar/\(userId)", false)
    }

    private func avatarRequest(for userId: Int, store: PerAccountStore) -> URLRequest? {
        if let avatarUrl = store.users[userId]?.avatarUrl {
            return URL(string: avatarUrl, relativeTo: store.connection.realmURL)
                .map { URLRequest(url: $0.absoluteURL) }
        }
        return try? store.connection.authorizedURLRequest(path: "/avatar/\(userId)")
    }

    /// The avatar already in memory or on disk — what a row draws on its
    /// first frame, before its task runs.
    func cachedImage(for userId: Int, store: PerAccountStore) -> PlatformImage? {
        if let demo = ScreenshotMode.avatar(for: userId) { return demo }
        return cachedImage(key: avatarKey(for: userId, store: store).key)
    }

    func image(for userId: Int, store: PerAccountStore) async -> PlatformImage? {
        if let demo = ScreenshotMode.avatar(for: userId) { return demo }
        let (key, versioned) = avatarKey(for: userId, store: store)
        if let cached = cachedImage(key: key) {
            if !versioned, refreshed.insert(key).inserted {
                // For the next render; this one keeps the cached face.
                Task { _ = await fetch(key: key, request: avatarRequest(for: userId, store: store)) }
            }
            return cached
        }
        return await fetch(key: key, request: avatarRequest(for: userId, store: store))
    }

    private func cachedImage(key: String) -> PlatformImage? {
        if let hit = cache.object(forKey: key as NSString) {
            return hit
        }
        guard !notOnDisk.contains(key) else { return nil }
        let file = Self.diskFile(for: key)
        guard let data = try? Data(contentsOf: file), let image = PlatformImage(data: data) else {
            notOnDisk.insert(key)
            return nil
        }
        cache.setObject(image, forKey: key as NSString)
        Self.touch(file)
        return image
    }

    /// One fetch per avatar however many rows ask (a busy sender's face is
    /// on every one of their messages).
    private func fetch(key: String, request: URLRequest?) async -> PlatformImage? {
        if let running = inflight[key] {
            return await running.value
        }
        guard let request else { return nil }
        let task = Task { () -> PlatformImage? in
            guard let (data, _) = try? await ApiConnection.mediaSession.data(for: request),
                  let image = PlatformImage(data: data)
            else { return nil }
            cache.setObject(image, forKey: key as NSString)
            notOnDisk.remove(key)
            Self.write(data, to: Self.diskFile(for: key))
            return image
        }
        inflight[key] = task
        defer { inflight[key] = nil }
        return await task.value
    }

    nonisolated private static func diskFile(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        return diskRoot.appendingPathComponent(digest.map { String(format: "%02x", $0) }.joined())
    }

    nonisolated private static func write(_ data: Data, to file: URL) {
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(
                at: diskRoot, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Marks a cached avatar as just shown, so the sweep keeps it.
    nonisolated private static func touch(_ file: URL) {
        Task.detached(priority: .background) {
            try? FileManager.default.setAttributes(
                [.modificationDate: Date()], ofItemAtPath: file.path)
        }
    }

    /// Removes avatars nobody has shown in two months, in the background.
    nonisolated static func scheduleSweep() {
        Task.detached(priority: .background) {
            let cutoff = Date().addingTimeInterval(-diskRetention)
            let files = (try? FileManager.default.contentsOfDirectory(
                at: diskRoot, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for file in files {
                let modified = (try? file.resourceValues(
                    forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let modified, modified < cutoff {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    /// The realm's square icon (the register snapshot carries its URL).
    func realmIcon(store: PerAccountStore) async -> PlatformImage? {
        if let demo = ScreenshotMode.realmIcon { return demo }
        return await realmImage(path: store.realmIconUrl, cacheKey: "realm-icon", store: store)
    }

    /// The realm's wide organization logo, when uploaded (night variant in
    /// dark appearance).
    func realmLogo(store: PerAccountStore, dark: Bool) async -> PlatformImage? {
        await realmImage(
            path: store.realmLogoPath(dark: dark),
            cacheKey: dark ? "realm-logo-night" : "realm-logo", store: store)
    }

    /// The icon as last persisted, for the toolbar's first frame.
    func cachedRealmIcon(store: PerAccountStore) -> PlatformImage? {
        if let demo = ScreenshotMode.realmIcon { return demo }
        return cachedRealmImage(path: store.realmIconUrl, cacheKey: "realm-icon", store: store)
    }

    /// The logo as last persisted, for the toolbar's first frame.
    func cachedRealmLogo(store: PerAccountStore, dark: Bool) -> PlatformImage? {
        cachedRealmImage(
            path: store.realmLogoPath(dark: dark),
            cacheKey: dark ? "realm-logo-night" : "realm-logo", store: store)
    }

    private func cachedRealmImage(
        path: String?, cacheKey: String, store: PerAccountStore
    ) -> PlatformImage? {
        guard path != nil else { return nil }
        let key = "\(store.connection.realmURL.absoluteString)|\(cacheKey)"
        if let hit = cache.object(forKey: key as NSString) {
            return hit
        }
        guard !notOnDisk.contains(key) else { return nil }
        guard let data = store.cachedBrandImageData(key: cacheKey),
              let image = PlatformImage(data: data)
        else {
            notOnDisk.insert(key)
            return nil
        }
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    private func realmImage(
        path: String?, cacheKey: String, store: PerAccountStore
    ) async -> PlatformImage? {
        let key = "\(store.connection.realmURL.absoluteString)|\(cacheKey)"
        guard let path,
              let url = URL(string: path, relativeTo: store.connection.realmURL)
        else { return nil }
        let request = URLRequest(url: url.absoluteURL)
        // Offline-first: the copy persisted last session renders
        // immediately; the network refreshes it in the background for the
        // next render (realm branding rarely changes).
        if let cached = cachedRealmImage(path: path, cacheKey: cacheKey, store: store) {
            if refreshed.insert(key).inserted {
                let data = store.cachedBrandImageData(key: cacheKey)
                Task {
                    guard let (fresh, _) = try? await ApiConnection.mediaSession.data(for: request),
                          fresh != data,
                          let freshImage = PlatformImage(data: fresh)
                    else { return }
                    store.saveBrandImageData(fresh, key: cacheKey)
                    self.cache.setObject(freshImage, forKey: key as NSString)
                }
            }
            return cached
        }
        guard let (data, _) = try? await ApiConnection.mediaSession.data(for: request),
              let image = PlatformImage(data: data)
        else { return nil }
        store.saveBrandImageData(data, key: cacheKey)
        cache.setObject(image, forKey: key as NSString)
        notOnDisk.remove(key)
        refreshed.insert(key)
        return image
    }
}

/// The realm's branding for the toolbar above the sidebar: the wide
/// uploaded organization logo when there is one, else the square realm
/// icon, else the realm's initial while loading.
/// The server-name-in-titles preference's default: on for macOS and
/// iPad, off for iPhone — its narrow titles have no room for a prefix.
var serverNameInTitlesDefault: Bool {
    #if os(macOS)
    true
    #else
    UIDevice.current.userInterfaceIdiom != .phone
    #endif
}

/// navigationTitle with the server name prefixed ("Twarge: Git › …"),
/// preference-gated — with several servers connected at once, the title
/// says which one this window is on.
private struct ServerPrefixedTitle: ViewModifier {
    let store: PerAccountStore
    let title: String
    @AppStorage("serverNameInTitles") private var serverNameInTitles =
        serverNameInTitlesDefault

    func body(content: Content) -> some View {
        let name = store.realmName ?? ""
        content.navigationTitle(
            serverNameInTitles && !name.isEmpty ? "\(name): \(title)" : title)
    }
}

extension View {
    func serverTitled(_ title: String, store: PerAccountStore) -> some View {
        modifier(ServerPrefixedTitle(store: store, title: title))
    }

    /// Mail's line under the title ("12 unread"): beneath the large
    /// title, then beneath the inline title once that scrolls away (the
    /// window subtitle on macOS). Empty shows none; none on visionOS.
    func subtitled(_ text: @escaping () -> String) -> some View {
        modifier(LiveSubtitle(text: text))
    }
}

/// Evaluates its text in its own body, so a changing count re-renders
/// only the title — not the feed the modifier wraps.
private struct LiveSubtitle: ViewModifier {
    let text: () -> String

    func body(content: Content) -> some View {
        #if os(macOS)
        content.navigationSubtitle(text())
        #elseif os(visionOS)
        // No navigation subtitle on visionOS: the title stands alone.
        content
        #else
        content.navigationSubtitle(text())
        #endif
    }
}

extension PerAccountStore {
    /// A channel's display name, from the realm's channel list or the
    /// user's subscriptions.
    func channelName(_ streamId: Int) -> String {
        channels[streamId]?.name ?? subscriptions[streamId]?.name ?? "channel"
    }
}

/// "12 unread" — or no subtitle at all when nothing is.
func unreadSubtitle(_ count: Int) -> String {
    count > 0 ? "\(count.formatted()) unread" : ""
}

struct RealmLogoView: View {
    let store: PerAccountStore
    /// The bar's available content height (macOS toolbars are shorter
    /// than iPad navigation bars); width scales with it.
    var height: CGFloat = 20
    /// Available width for the mark, when the caller measures it (the
    /// macOS sidebar bar): a wide logo that would overflow falls back
    /// to the square realm icon — macOS toolbars otherwise push the
    /// overflowing item into a ">>" submenu. nil = no width gate.
    var maxWidth: CGFloat?

    @Environment(\.colorScheme) private var colorScheme
    // Both variants stay loaded and body picks by appearance. iOS renders
    // backgrounded apps in BOTH appearances for app-switcher snapshots, so
    // state written by an appearance-keyed task holds whichever variant the
    // last (possibly off-screen) pass requested — the night logo then
    // shows in light mode until something re-runs the task.
    @State private var dayLogo: PlatformImage?
    @State private var nightLogo: PlatformImage?
    @State private var icon: PlatformImage?

    // Until the tasks have run, the persisted copies: the toolbar's first
    // frame has the brand rather than the initial (which then popped to
    // the image a network round trip later).
    private var logo: PlatformImage? {
        let dark = colorScheme == .dark
        return (dark ? nightLogo : dayLogo)
            ?? AvatarLoader.shared.cachedRealmLogo(store: store, dark: dark)
    }

    private var shownIcon: PlatformImage? {
        icon ?? AvatarLoader.shared.cachedRealmIcon(store: store)
    }

    /// The wide logo only when it fits the measured room at full size.
    private var fittedLogo: PlatformImage? {
        guard let logo else { return nil }
        guard let maxWidth else { return logo }
        let aspect = logo.size.width / max(logo.size.height, 1)
        return height * aspect <= maxWidth ? logo : nil
    }

    var body: some View {
        Group {
            if let logo = fittedLogo {
                Image(platform: logo)
                    .resizable()
                    .scaledToFit()
                    .frame(height: height)
                    .frame(maxWidth: height * 7.5, alignment: .leading)
                    // Ideal size always: a crowded toolbar otherwise
                    // squeezes the width, and scaledToFit shrinks the
                    // whole mark with it.
                    .fixedSize()
            } else if let icon = shownIcon {
                Image(platform: icon)
                    .resizable()
                    .scaledToFill()
                    .frame(width: height, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: height / 4))
            } else {
                let name = store.realmName ?? store.connection.realmURL.host() ?? "?"
                Text(String(name.prefix(1)).uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: height, height: height)
                    .background(
                        .quaternary.opacity(0.6),
                        in: RoundedRectangle(cornerRadius: height / 4))
            }
        }
        .help(store.realmName ?? store.connection.realmURL.host() ?? "")
        // Separately: one variant still on the network mustn't hold back
        // the ones already cached.
        .task(id: store.accountId) {
            dayLogo = await AvatarLoader.shared.realmLogo(store: store, dark: false)
        }
        .task(id: store.accountId) {
            nightLogo = await AvatarLoader.shared.realmLogo(store: store, dark: true)
        }
        // The icon loads regardless (cached): it's the live fallback
        // whenever a resize squeezes the wide logo out.
        .task(id: store.accountId) {
            icon = await AvatarLoader.shared.realmIcon(store: store)
        }
    }
}

/// Fetches and caches custom realm emoji images, pre-sized for inline text
/// embedding. Observable so text that fell back to `:name:` re-renders once
/// the image arrives.
@MainActor
@Observable
final class EmojiImageLoader {
    static let shared = EmojiImageLoader()
    private(set) var images: [String: PlatformImage] = [:]
    @ObservationIgnored private var inflight: Set<String> = []

    /// Returns the cached image, kicking off a fetch on miss (nil this pass;
    /// observation re-renders callers when it lands).
    func image(src: String, connection: ApiConnection) -> PlatformImage? {
        if let image = images[src] {
            return image
        }
        guard !inflight.contains(src) else { return nil }
        inflight.insert(src)
        Task {
            let request: URLRequest?
            if src.hasPrefix("http") {
                request = URL(string: src).map { URLRequest(url: $0) }
            } else {
                request = try? connection.authorizedURLRequest(path: src)
            }
            guard let request,
                  let (data, _) = try? await ApiConnection.mediaSession.data(for: request),
                  let image = PlatformImage(data: data)
            else { return }
            let height: CGFloat = 16
            let ratio = image.size.height > 0 ? image.size.width / image.size.height : 1
            let target = CGSize(width: height * ratio, height: height)
            #if canImport(AppKit)
            image.size = target
            images[src] = image
            #else
            // UIImage.size is immutable — redraw at the inline-emoji size.
            images[src] = UIGraphicsImageRenderer(size: target).image { _ in
                image.draw(in: CGRect(origin: .zero, size: target))
            }
            #endif
        }
        return nil
    }
}

/// A user avatar: the real image when available, initials while loading or
/// on failure.
struct AvatarView: View {
    let store: PerAccountStore
    let userId: Int
    var size: CGFloat = 34

    @State private var image: PlatformImage?

    var body: some View {
        // The cached face until the task has run, so a row draws it on its
        // first frame instead of initials. Looked up here, not in init: an
        // init runs in the parent's body, which would then re-render on
        // every change to the user list.
        let shown = image ?? AvatarLoader.shared.cachedImage(for: userId, store: store)
        Group {
            if let shown {
                Image(platform: shown)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(.circle)
            } else {
                InitialsAvatar(
                    name: store.users[userId]?.fullName ?? "?", seed: userId, size: size)
            }
        }
        .task(id: userId) {
            image = await AvatarLoader.shared.image(for: userId, store: store)
        }
    }
}

/// Presence indicator: green = active, orange = idle, hollow = offline.
struct PresenceDot: View {
    let state: PresenceState

    // Sized to the platform's type: 8pt beside macOS's 13pt sidebar
    // rows read right; iOS's body-sized rows want ~50% more.
    #if os(macOS)
    private static let size: CGFloat = 8
    private static let stroke: CGFloat = 1.5
    #else
    private static let size: CGFloat = 12
    private static let stroke: CGFloat = 2
    #endif

    var body: some View {
        Group {
            switch state {
            case .active:
                Circle().fill(.green)
            case .idle:
                Circle().fill(.orange)
            case .offline:
                Circle().strokeBorder(.tertiary, lineWidth: Self.stroke)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .help(helpText)
    }

    private var helpText: String {
        switch state {
        case .active: "Active"
        case .idle: "Idle"
        case .offline: "Offline"
        }
    }
}

struct InitialsAvatar: View {
    let name: String
    let seed: Int
    var size: CGFloat = 34

    private var initials: String {
        let parts = name.split(separator: " ")
        let first = parts.first?.first.map(String.init) ?? "?"
        let last = parts.dropFirst().first?.first.map(String.init) ?? ""
        return (first + last).uppercased()
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.stableColor(for: seed).gradient, in: .circle)
    }
}

// MARK: - Titles and links

extension ConversationKey {
    @MainActor
    /// Zulip's hash encoding: encodeURIComponent, then `%` → `.` (so the
    /// fragment survives routers that split on `%`).
    static func encodeHashComponent(_ text: String) -> String {
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return (text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text)
            .replacingOccurrences(of: "%", with: ".")
    }

    /// The web-app permalink to a message ("copy link to message" /
    /// quote-and-reply's [said](…) target).
    static func permalink(to message: Message, in store: PerAccountStore) -> String {
        var base = store.connection.realmURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let narrow: String
        if let streamId = message.streamId {
            let name = (store.channels[streamId]?.name
                ?? store.subscriptions[streamId]?.name ?? "")
                .replacingOccurrences(of: " ", with: "-")
            narrow = "channel/\(streamId)-\(encodeHashComponent(name))"
                + "/topic/\(encodeHashComponent(message.subject))"
        } else if case .users(let recipients) = message.displayRecipient {
            let ids = recipients.map(\.id).sorted().map(String.init).joined(separator: ",")
            narrow = "dm/\(ids)-dm"
        } else {
            narrow = ""
        }
        return "\(base)/#narrow/\(narrow)/near/\(message.id)"
    }

    /// The web-app permalink to a channel ("copy link to channel").
    @MainActor
    static func channelLink(streamId: Int, in store: PerAccountStore) -> String {
        var base = store.connection.realmURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let name = (store.channels[streamId]?.name
            ?? store.subscriptions[streamId]?.name ?? "")
            .replacingOccurrences(of: " ", with: "-")
        return "\(base)/#narrow/channel/\(streamId)-\(encodeHashComponent(name))"
    }

    /// The web-app permalink to this conversation (topic or DM), without a
    /// message anchor.
    @MainActor
    func link(in store: PerAccountStore) -> String {
        switch self {
        case .topic(let streamId, let topic):
            return Self.channelLink(streamId: streamId, in: store)
                + "/topic/\(Self.encodeHashComponent(topic))"
        case .dm(let joined):
            var base = store.connection.realmURL.absoluteString
            while base.hasSuffix("/") { base.removeLast() }
            // The self-DM key has no participants; link it as dm with self.
            let ids = joined.isEmpty ? String(store.selfUserId) : joined
            return "\(base)/#narrow/dm/\(ids)-dm"
        }
    }

    /// Zulip markup referencing a channel — `#**name**`, which a message
    /// renders as a channel link ("Copy Channel Reference", # autocomplete).
    @MainActor
    static func channelReference(streamId: Int, in store: PerAccountStore) -> String {
        let name = store.channels[streamId]?.name ?? store.subscriptions[streamId]?.name ?? ""
        guard !breaksReferenceSyntax(name) else {
            return "[#\(escapeReferenceText(name))](\(channelLink(streamId: streamId, in: store)))"
        }
        return "#**\(name)**"
    }

    /// Zulip markup referencing this conversation: `#**channel>topic**`
    /// for a topic; a DM has no reference syntax, so its web link.
    @MainActor
    func reference(in store: PerAccountStore) -> String {
        guard case .topic(let streamId, let topic) = self else { return link(in: store) }
        let channel = store.channels[streamId]?.name ?? store.subscriptions[streamId]?.name ?? ""
        guard !Self.breaksReferenceSyntax(channel), !Self.breaksReferenceSyntax(topic) else {
            let text = "#\(Self.escapeReferenceText(channel)) > \(Self.escapeReferenceText(topic))"
            return "[\(text)](\(link(in: store)))"
        }
        return "#**\(channel)>\(topic)**"
    }

    /// Characters that end or corrupt the `#**…**` syntax, as the web
    /// app's topic_link_util checks them: those names get a markdown link
    /// instead.
    private static func breaksReferenceSyntax(_ name: String) -> Bool {
        name.contains { "`>*&[]".contains($0) } || name.contains("$$")
    }

    /// The web app's escapes for a fallback link's text.
    private static func escapeReferenceText(_ text: String) -> String {
        var result = ""
        var pendingDollar = false
        for character in text {
            if pendingDollar {
                pendingDollar = false
                if character == "$" {
                    result += "&#36;&#36;"
                    continue
                }
                result.append("$")
            }
            switch character {
            case "`": result += "&#96;"
            case ">": result += "&gt;"
            case "*": result += "&#42;"
            case "&": result += "&amp;"
            case "[": result += "&#91;"
            case "]": result += "&#93;"
            case "$": pendingDollar = true
            default: result.append(character)
            }
        }
        if pendingDollar { result.append("$") }
        return result
    }

    func displayTitle(in store: PerAccountStore) -> String {
        switch self {
        case .dm(let joined):
            let ids = joined.split(separator: ",").compactMap { Int($0) }
            if ids.isEmpty { return "Yourself" }
            return ids.map { store.users[$0]?.fullName ?? "User \($0)" }
                .joined(separator: ", ")
        case .topic(let streamId, let topic):
            let channel = (store.channels[streamId]?.name ?? store.subscriptions[streamId]?.name)
                .map { "#\($0)" } ?? "#?"
            let display = TopicName.displayName(topic)
            return display.isEmpty ? channel : display
        }
    }
}

/// Bridges `InternalLink` to the custom URL scheme the content renderer
/// embeds and `MainSplitView`'s OpenURLAction decodes.
extension InternalLink {
    var appURL: URL? {
        var components = URLComponents()
        components.scheme = "zephyr"
        components.host = "narrow"
        switch self {
        case .channel(let streamId):
            components.queryItems = [URLQueryItem(name: "stream", value: String(streamId))]
        case .topic(let streamId, let topic, let near):
            components.queryItems = [
                URLQueryItem(name: "stream", value: String(streamId)),
                URLQueryItem(name: "topic", value: topic),
            ]
            if let near {
                components.queryItems?.append(URLQueryItem(name: "near", value: String(near)))
            }
        case .dm(let userIds, let near):
            components.queryItems = [
                URLQueryItem(name: "dm", value: userIds.map(String.init).joined(separator: ","))
            ]
            if let near {
                components.queryItems?.append(URLQueryItem(name: "near", value: String(near)))
            }
        case .starred:
            components.queryItems = [URLQueryItem(name: "is", value: "starred")]
        case .mentions:
            components.queryItems = [URLQueryItem(name: "is", value: "mentioned")]
        case .recent:
            components.queryItems = [URLQueryItem(name: "view", value: "recent")]
        case .inbox:
            components.queryItems = [URLQueryItem(name: "view", value: "inbox")]
        case .combinedFeed:
            components.queryItems = [URLQueryItem(name: "view", value: "combined")]
        case .drafts:
            components.queryItems = [URLQueryItem(name: "view", value: "drafts")]
        case .search(let text, let senderId, let streamId, let topic, let day):
            var items = [URLQueryItem(name: "search", value: text ?? "")]
            if let senderId {
                items.append(URLQueryItem(name: "sender", value: String(senderId)))
            }
            if let streamId {
                items.append(URLQueryItem(name: "stream", value: String(streamId)))
            }
            if let topic {
                items.append(URLQueryItem(name: "topic", value: topic))
            }
            if let day {
                items.append(URLQueryItem(name: "date", value: day.iso))
            }
            components.queryItems = items
        }
        return components.url
    }

    init?(appURL: URL) {
        guard appURL.scheme == "zephyr", appURL.host() == "narrow",
              let components = URLComponents(url: appURL, resolvingAgainstBaseURL: false)
        else { return nil }
        let value = { (name: String) in
            components.queryItems?.first(where: { $0.name == name })?.value
        }
        let near = value("near").flatMap(Int.init)
        // Search first: its items can include stream/topic scope.
        if let text = value("search") {
            self = .search(
                text: text.isEmpty ? nil : text,
                senderId: value("sender").flatMap(Int.init),
                streamId: value("stream").flatMap(Int.init),
                topic: value("topic"),
                day: value("date").flatMap(CalendarDay.init(iso:)))
        } else if let view = value("view") {
            switch view {
            case "recent": self = .recent
            case "inbox": self = .inbox
            case "combined": self = .combinedFeed
            case "drafts": self = .drafts
            default: return nil
            }
        } else if let streamValue = value("stream"), let streamId = Int(streamValue) {
            if let topic = value("topic") {
                self = .topic(streamId: streamId, topic: topic, nearMessageId: near)
            } else {
                self = .channel(streamId: streamId)
            }
        } else if let dm = value("dm") {
            let ids = dm.split(separator: ",").compactMap { Int($0) }
            guard !ids.isEmpty else { return nil }
            self = .dm(userIds: ids, nearMessageId: near)
        } else if let view = value("is") {
            switch view {
            case "starred": self = .starred
            case "mentioned": self = .mentions
            default: return nil
            }
        } else {
            return nil
        }
    }

    /// The in-app destination (with the message to land on, when the link
    /// carries one). The store, when available, resolves display names for
    /// search tokens.
    func destination(
        selfUserId: Int, store: PerAccountStore?
    ) -> (destination: Destination, near: Int?) {
        switch self {
        case .channel(let streamId):
            return (.channel(streamId: streamId), nil)
        case .topic(let streamId, let topic, let near):
            return (.conversation(.topic(streamId: streamId, topic: topic)), near)
        case .dm(let userIds, let near):
            return (
                .conversation(Unreads.dmKey(participantIds: userIds, selfUserId: selfUserId)),
                near)
        case .starred:
            return (.starred, nil)
        case .mentions:
            return (.mentions, nil)
        case .recent, .inbox:
            // Zulip's Inbox has no direct analog; Recent is the closest.
            return (.recentConversations, nil)
        case .combinedFeed:
            return (.combinedFeed, nil)
        case .drafts:
            return (.drafts, nil)
        case .search(let text, let senderId, let streamId, let topic, let day):
            var tokens: [SearchToken] = []
            if let streamId {
                let name = store?.channels[streamId]?.name
                    ?? store?.subscriptions[streamId]?.name ?? "channel"
                tokens.append(.channel(streamId: streamId, name: name))
            }
            if let topic {
                tokens.append(.topic(topic))
            }
            if let senderId {
                let name = store?.users[senderId]?.fullName ?? "User \(senderId)"
                tokens.append(.sender(userId: senderId, name: name))
            }
            if let day {
                tokens.append(.date(day))
            }
            return (.search(SearchQuery(tokens: tokens, text: text ?? "")), nil)
        }
    }
}

/// Messages-style day labels: Today, Yesterday, weekday within a week,
/// then dates.
func daySeparatorLabel(for date: Date) -> String {
    let calendar = Calendar.current
    let now = AppClock.now
    if calendar.isDate(date, inSameDayAs: now) {
        return String(localized: "Today")
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
       calendar.isDate(date, inSameDayAs: yesterday) {
        return String(localized: "Yesterday")
    }
    if let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)),
       date >= weekAgo {
        return date.formatted(.dateTime.weekday(.wide))
    }
    return date.formatted(date: .abbreviated, time: .omitted)
}

// MARK: - Sharing

#if canImport(UIKit)
/// Items staged for the system share sheet.
struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// The system share sheet (AirDrop, Messages, Save to Files, print…) as
/// sheet content. `onComplete` must clear the presenting state — the
/// controller's completion dismisses only the UIKit side, and a stale
/// item binding would re-present.
struct ShareActivityView: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: () -> Void = {}

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: items, applicationActivities: nil)
        let complete = onComplete
        controller.completionWithItemsHandler = { _, _, _, _ in
            complete()
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

/// A message as share-sheet text — attribution line plus plain content, so
/// it pastes cleanly and prints legibly. Parses the message's HTML when the
/// caller has no cached MessageContent at hand.
@MainActor
func messageShareText(_ message: Message, content: MessageContent? = nil) -> String {
    let parsed = content ?? ContentParser.parse(html: message.content)
    let date = Date(timeIntervalSince1970: TimeInterval(message.timestamp))
        .formatted(date: .abbreviated, time: .shortened)
    return "\(message.senderFullName) — \(date)\n\(parsed.plainText)"
}

/// A copied message's plain-text face — what a paste outside the app
/// lands: just the sender and the message text.
@MainActor
func messageCopyText(_ message: Message, content: MessageContent? = nil) -> String {
    let parsed = content ?? ContentParser.parse(html: message.content)
    return "\(message.senderFullName): \(parsed.plainText)"
}

/// Zulip's quote block from a message's raw markdown — quote-and-reply,
/// forwarding, and ⌘C copy share this form:
///   @_**Name|id** [said](permalink):
///   ```quote
///   …
///   ```
@MainActor
func messageQuoteBlock(_ message: Message, raw: String, store: PerAccountStore) -> String {
    let link = ConversationKey.permalink(to: message, in: store)
    return """
        @_**\(message.senderFullName)|\(message.senderId)** [said](\(link)):
        ```quote
        \(raw)
        ```

        """
}
