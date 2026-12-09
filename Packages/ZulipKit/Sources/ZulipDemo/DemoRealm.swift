import Foundation
import ZulipAPI
import ZulipTestSupport

/// A canned Zulip organization for screenshots and demos: Skylark Weather,
/// an invented co-op of weather-station volunteers (see `DemoContent`).
/// `transport(now:timeZone:)` answers the app's requests as a server would,
/// built on ZulipTestSupport's `FakeTransport` and fixtures, so a demo
/// account needs no network, no Keychain and no real organization. Every
/// run sees the same people, channels, messages and times.
public enum DemoRealm {
    public static let realmURL = URL(string: "https://skylark.example")!
    public static let realmName = DemoContent.realmName
    public static let selfUserId = DemoContent.selfUserId
    public static var selfEmail: String {
        DemoContent.people.first { $0.id == selfUserId }!.email
    }
    /// The demo account's id, fixed so per-account settings stay put.
    public static let accountId = UUID(uuidString: "5C1A2B7E-0D3F-4E6A-9B8C-7A1D2E3F4B5C")!

    /// The demo's "now": a Tuesday morning at 9:41, the time the status
    /// bar shows in screenshots. Messages are dated relative to it.
    public static let referenceDate: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 11
        components.day = 17
        components.hour = 9
        components.minute = 41
        components.timeZone = referenceTimeZone
        return Calendar(identifier: .gregorian).date(from: components)!
    }()
    public static let referenceTimeZone = TimeZone(identifier: "America/New_York")!

    /// The topic the iPhone's Channel shot opens, and the search the
    /// Search shots show.
    public static let featuredTopic = DemoContent.featuredTopic
    public static let searchTerm = DemoContent.searchTerm

    /// A transport that serves the demo realm. Message times are laid out
    /// around `now`, read in `timeZone`.
    public static func transport(
        now: Date = referenceDate, timeZone: TimeZone = referenceTimeZone
    ) -> any ApiTransport {
        let server = DemoServer(now: now, timeZone: timeZone)
        return FakeTransport(responder: { server.respond(to: $0) })
    }

    // MARK: Pictures

    static let realmIconPath = "/user_avatars/demo/realm/icon.png?version=1"

    /// A person's avatar: generated pictures, not photos of anyone
    /// (Scripts/screenshots/make-demo-avatars.swift draws them).
    public static func avatarPNG(userId: Int) -> Data? {
        resource("avatar-\(userId)")
    }

    /// The organization's square icon.
    public static var realmIconPNG: Data? {
        resource("realm-icon")
    }

    private static func resource(_ name: String) -> Data? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Pictures")
        else { return nil }
        return try? Data(contentsOf: url)
    }
}
