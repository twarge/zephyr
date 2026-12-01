import Foundation

/// Who is reading a message: decides which of its mentions are addressed
/// to them (the web app's `user-mention-me`), for the stronger pill.
public struct MentionReader: Sendable, Hashable {
    public var userId: Int
    /// Every group the reader belongs to, subgroup membership included.
    public var groupIds: Set<Int>
    /// Whether the message's @topic reached the reader — only the server
    /// knows who a topic's participants are (the `topic_wildcard_mentioned`
    /// flag).
    public var isTopicParticipant: Bool

    public init(userId: Int, groupIds: Set<Int> = [], isTopicParticipant: Bool = false) {
        self.userId = userId
        self.groupIds = groupIds
        self.isTopicParticipant = isTopicParticipant
    }
}

extension MentionNode {
    /// Whether this mention is addressed to the reader: by name, through
    /// a group they belong to, or by a wildcard. Silent mentions address
    /// no one.
    public func addresses(_ reader: MentionReader) -> Bool {
        guard !silent else { return false }
        switch target {
        case .user(let id):
            return id == reader.userId
        case .userGroup(let id):
            return id.map(reader.groupIds.contains) ?? false
        case .channelWildcard:
            return true
        case .topicWildcard:
            return reader.isTopicParticipant
        }
    }
}
