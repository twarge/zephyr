import Foundation

/// Whether a channel takes named topics, the empty "general chat" topic,
/// or both (`topics_policy`, Zulip 11+: FL 392, `empty_topic_only` FL 404).
/// The realm-wide default (`realm_topics_policy`) uses the same strings
/// but only ever `allow_empty_topic` or `disable_empty_topic`.
public enum TopicsPolicy: String, Sendable, Hashable, Codable {
    /// Named topics, plus the realm default for the empty topic.
    case inherit
    case allowEmptyTopic = "allow_empty_topic"
    case disableEmptyTopic = "disable_empty_topic"
    /// A "general chat" channel: the empty topic only.
    case emptyTopicOnly = "empty_topic_only"

    /// A value from a newer server reads as `inherit`, which defers to
    /// the realm default rather than failing the whole snapshot.
    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TopicsPolicy(rawValue: raw) ?? .inherit
    }
}

/// A channel (API name: stream), as in the register `streams` list and
/// `stream` events.
public struct ZulipStream: Decodable, Sendable, Hashable, Identifiable {
    public var streamId: Int
    public var name: String
    public var description: String
    public var inviteOnly: Bool
    public var isWebPublic: Bool?
    public var isArchived: Bool?
    /// The channel folder this channel is filed under (Zulip 12+), if any.
    public var folderId: Int?
    /// Per-channel grants on top of the realm's delete permissions
    /// (Zulip 11+).
    public var canDeleteAnyMessageGroup: GroupSettingValue?
    public var canDeleteOwnMessageGroup: GroupSettingValue?
    /// Nil on servers below FL 392.
    public var topicsPolicy: TopicsPolicy?

    public var id: Int { streamId }
}

/// A sidebar grouping of channels (register `channel_folders`, Zulip 12+).
public struct ChannelFolder: Decodable, Sendable, Hashable, Identifiable {
    public var id: Int
    public var name: String
    /// 0-indexed display order.
    public var order: Int
}

/// A subscription: a channel plus the user's per-channel settings (subset).
/// Fields beyond id/name are lenient because we only rely on them for display.
public struct Subscription: Decodable, Sendable, Hashable, Identifiable {
    public var streamId: Int
    public var name: String
    public var description: String?
    public var color: String?
    public var isMuted: Bool?
    public var pinToTop: Bool?
    public var inviteOnly: Bool?
    /// Per-channel "notify for all messages" (nil = realm default off).
    public var desktopNotifications: Bool?
    /// Whether wildcard mentions (@all, @topic) notify like personal ones
    /// in this channel (nil = the user-level `wildcard_mentions_notify`).
    public var wildcardMentionsNotify: Bool?
    /// Server-computed average messages per week, for autocomplete
    /// ranking of channels with no locally-known activity.
    public var streamWeeklyTraffic: Int?
    /// The channel's topics policy, as on `ZulipStream`.
    public var topicsPolicy: TopicsPolicy?

    public var id: Int { streamId }
    public var muted: Bool { isMuted ?? false }

    public init(
        streamId: Int, name: String, description: String? = nil, color: String? = nil,
        isMuted: Bool? = nil, pinToTop: Bool? = nil, inviteOnly: Bool? = nil,
        desktopNotifications: Bool? = nil, wildcardMentionsNotify: Bool? = nil,
        streamWeeklyTraffic: Int? = nil, topicsPolicy: TopicsPolicy? = nil
    ) {
        self.streamId = streamId
        self.name = name
        self.description = description
        self.color = color
        self.isMuted = isMuted
        self.pinToTop = pinToTop
        self.inviteOnly = inviteOnly
        self.desktopNotifications = desktopNotifications
        self.wildcardMentionsNotify = wildcardMentionsNotify
        self.streamWeeklyTraffic = streamWeeklyTraffic
        self.topicsPolicy = topicsPolicy
    }
}
