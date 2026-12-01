import Foundation
import ZulipAPI
import ZulipContent

/// Wildcard and user-group mentions: who a mention reaches, which ones
/// count like personal mentions, and which groups compose may offer.
extension PerAccountStore {
    /// Recomputes the user's own memberships after `userGroups` changed.
    func userGroupsDidChange() {
        let ids = Self.groupIds(containing: selfUserId, in: userGroups.values)
        if ids != selfGroupIds { selfGroupIds = ids }
    }

    /// Whether the user belongs to the group, directly or through a
    /// subgroup.
    public func isSelfInGroup(_ groupId: Int) -> Bool {
        selfGroupIds.contains(groupId)
    }

    /// The reader a message's mention pills are drawn for (a mention
    /// addressed to them draws stronger).
    public func mentionReader(for message: Message) -> MentionReader {
        MentionReader(
            userId: selfUserId, groupIds: selfGroupIds,
            isTopicParticipant: (message.flags ?? []).contains("topic_wildcard_mentioned"))
    }

    /// Whether an unread message counts as an unread mention — the rule
    /// behind the server's `unread_msgs.mentions`: every direct mention
    /// (group mentions set the same `mentioned` flag), and wildcard
    /// mentions outside muted topics and channels.
    func isUnreadMention(_ message: Message, flags: [String]) -> Bool {
        if flags.contains(Message.directMentionFlag) { return true }
        guard !Message.wildcardMentionFlags.isDisjoint(with: flags) else { return false }
        return isShownInHome(message)
    }

    /// Whether a message's mention notifies like a personal one: direct
    /// and group mentions always; wildcard mentions outside muted topics
    /// and channels, unless the user turned wildcard notifications off —
    /// for the channel, or for every channel that doesn't say otherwise.
    public func isNotifyingMention(_ message: Message, flags: [String]) -> Bool {
        if flags.contains(Message.directMentionFlag) { return true }
        guard !Message.wildcardMentionFlags.isDisjoint(with: flags) else { return false }
        guard let streamId = message.streamId else { return true }
        guard isShownInHome(message) else { return false }
        // The server's default for the user-level setting is on.
        return subscriptions[streamId]?.wildcardMentionsNotify ?? wildcardMentionsNotify ?? true
    }

    /// The groups the compose typeahead offers: active ones the user may
    /// mention. Servers without `can_mention_group` (before Zulip 8) let
    /// anyone mention any group that isn't a system group.
    public var mentionableGroups: [UserGroup] {
        userGroups.values.filter { group in
            guard group.deactivated != true, !group.name.isEmpty else { return false }
            guard let setting = group.canMentionGroup else {
                return group.isSystemGroup != true
            }
            return setting.contains(userId: selfUserId, groupIds: selfGroupIds)
        }
    }
}

/// The wildcard mentions compose offers. (`@**stream**`, the legacy
/// spelling of `@**channel**`, still renders but isn't offered.)
public enum WildcardMention: String, CaseIterable, Sendable {
    case all, everyone, channel, topic

    /// The Zulip markdown: `@**all**`, or `@_**all**` for one that
    /// notifies no one.
    public func markdown(silent: Bool = false) -> String {
        "@\(silent ? "_" : "")**\(rawValue)**"
    }

    /// The wildcards that make sense in a conversation: a DM thread has
    /// no channel or topic to address, only everyone in it.
    public static func available(inChannel: Bool) -> [WildcardMention] {
        inChannel ? allCases : [.all, .everyone]
    }
}

extension UserGroup {
    /// The Zulip markdown mentioning the group: `@*name*`, or `@_*name*`
    /// for one that notifies no one.
    public func mentionMarkdown(silent: Bool = false) -> String {
        "@\(silent ? "_" : "")*\(name)*"
    }
}

extension User {
    /// The Zulip markdown mentioning the user: `@**name**`, or
    /// `@_**name**` for one that notifies no one.
    public func mentionMarkdown(silent: Bool = false) -> String {
        "@\(silent ? "_" : "")**\(fullName)**"
    }
}
