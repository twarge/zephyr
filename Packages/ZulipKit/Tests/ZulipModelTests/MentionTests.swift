import Foundation
import Testing
import ZulipAPI
import ZulipContent
import ZulipTestSupport
@testable import ZulipModel

/// Wildcard (@all, @topic) and user-group mentions: group state, which
/// mentions count, and what compose offers.
@MainActor
struct MentionTests {
    /// The fixture snapshot (self is user 1, subscribed to channel 10)
    /// plus extra register and subscription fields.
    private func store(
        _ extra: String = "", subscriptionExtra: String = "", userSettings: String? = nil
    ) throws -> PerAccountStore {
        var json = Fixtures.registerJSON(queueId: "q1", userSettings: userSettings)
        json = json.replacingOccurrences(
            of: #""is_muted": false}"#, with: #""is_muted": false\#(subscriptionExtra)}"#)
        json = json.replacingOccurrences(of: #"{"result""#, with: "{\(extra) \"result\"")
        let account = Account(
            realmURL: URL(string: "https://test.example")!, email: "self@example.com", userId: 1)
        let connection = ApiConnection(
            realmURL: account.realmURL, email: account.email, apiKey: "key",
            transport: FakeTransport(defaultResponse: .hang))
        return PerAccountStore(
            account: account, connection: connection,
            snapshot: try ZulipJSON.decoder.decode(InitialSnapshot.self, from: Data(json.utf8)))
    }

    /// 1 ⊂ 2 (subgroup chain) holds self; 3 doesn't; 4 is a system group
    /// nobody may mention; 5 is deactivated.
    private let groups = #"""
        "realm_user_groups": [
            {"id": 1, "name": "backend", "description": "Backend team", "members": [1],
             "direct_subgroup_ids": [], "is_system_group": false, "can_mention_group": 4},
            {"id": 2, "name": "engineering", "members": [], "direct_subgroup_ids": [1],
             "is_system_group": false, "can_mention_group": 4},
            {"id": 3, "name": "design", "members": [2], "direct_subgroup_ids": [],
             "is_system_group": false, "can_mention_group": 3},
            {"id": 4, "name": "role:members", "members": [1, 2], "direct_subgroup_ids": [],
             "is_system_group": true, "can_mention_group": 6},
            {"id": 5, "name": "old team", "members": [1], "direct_subgroup_ids": [],
             "is_system_group": false, "deactivated": true, "can_mention_group": 4},
            {"id": 6, "name": "role:nobody", "members": [], "direct_subgroup_ids": [],
             "is_system_group": true, "can_mention_group": 6}],
        """#

    private func message(
        id: Int = 100, topic: String = "greetings", content: String = "<p>hello</p>",
        flags: [String]? = nil
    ) throws -> Message {
        try ZulipJSON.decoder.decode(
            Message.self,
            from: Data(Fixtures.channelMessageJSON(
                id: id, topic: topic, content: content, flags: flags).utf8))
    }

    private func deliver(
        _ store: PerAccountStore, id: Int, topic: String = "greetings", flags: [String],
        dm: Bool = false
    ) throws {
        try store.handleEvent(decodeEvent(Fixtures.messageEventJSON(
            eventId: id,
            message: dm
                ? Fixtures.dmMessageJSON(id: id)
                : Fixtures.channelMessageJSON(id: id, topic: topic),
            flags: flags)))
    }

    // MARK: Groups

    @Test func snapshotSeedsGroupsAndOwnMemberships() throws {
        let store = try store(groups)
        #expect(store.userGroups.count == 6)
        #expect(store.userGroups[1]?.name == "backend")
        #expect(store.userGroups[1]?.description == "Backend team")
        // Direct, through a subgroup, and the system group; not the
        // deactivated one.
        #expect(store.selfGroupIds == [1, 2, 4])
        #expect(store.isSelfInGroup(2))
        #expect(!store.isSelfInGroup(3))
        #expect(!store.isSelfInGroup(5))
    }

    @Test func groupEventsKeepGroupsAndMembershipsLive() throws {
        let store = try store(groups)
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "user_group", "op": "add_members", "group_id": 3, "user_ids": [1, 7]}"#))
        #expect(store.userGroups[3]?.members == [2, 1, 7])
        #expect(store.selfGroupIds == [1, 2, 3, 4])
        try store.handleEvent(decodeEvent(
            #"{"id": 2, "type": "user_group", "op": "remove_members", "group_id": 1, "user_ids": [1]}"#))
        // Leaving 1 also leaves 2, reached only through it.
        #expect(store.selfGroupIds == [3, 4])
        try store.handleEvent(decodeEvent(
            #"{"id": 3, "type": "user_group", "op": "add_subgroups", "group_id": 2, "direct_subgroup_ids": [3]}"#))
        #expect(store.userGroups[2]?.directSubgroupIds == [1, 3])
        #expect(store.selfGroupIds == [2, 3, 4])
        try store.handleEvent(decodeEvent(
            #"{"id": 4, "type": "user_group", "op": "remove_subgroups", "group_id": 2, "direct_subgroup_ids": [3]}"#))
        #expect(store.selfGroupIds == [3, 4])
        try store.handleEvent(decodeEvent(
            #"""
            {"id": 5, "type": "user_group", "op": "add", "group": {
                "id": 9, "name": "oncall", "description": "", "members": [1],
                "direct_subgroup_ids": [], "is_system_group": false, "can_mention_group": 4}}
            """#))
        #expect(store.userGroups[9]?.name == "oncall")
        #expect(store.selfGroupIds == [3, 4, 9])
        try store.handleEvent(decodeEvent(
            #"""
            {"id": 6, "type": "user_group", "op": "update", "group_id": 9,
             "data": {"name": "on-call", "description": "Pager duty"}}
            """#))
        #expect(store.userGroups[9]?.name == "on-call")
        #expect(store.userGroups[9]?.description == "Pager duty")
        #expect(store.userGroups[9]?.members == [1])
        // Deactivated: still known (old mentions name it), no longer a
        // membership.
        try store.handleEvent(decodeEvent(
            #"{"id": 7, "type": "user_group", "op": "update", "group_id": 9, "data": {"deactivated": true}}"#))
        #expect(store.userGroups[9]?.deactivated == true)
        #expect(store.selfGroupIds == [3, 4])
        try store.handleEvent(decodeEvent(
            #"{"id": 8, "type": "user_group", "op": "remove", "group_id": 3}"#))
        #expect(store.userGroups[3] == nil)
        #expect(store.selfGroupIds == [4])
        // An event for a group never seen changes nothing.
        try store.handleEvent(decodeEvent(
            #"{"id": 9, "type": "user_group", "op": "add_members", "group_id": 77, "user_ids": [1]}"#))
        #expect(store.selfGroupIds == [4])
    }

    @Test func mentionableGroupsHonorThePermission() throws {
        let store = try store(groups)
        // 1 and 2 let role:members mention them; 3 lets only its own
        // members; system and deactivated groups are out.
        #expect(Set(store.mentionableGroups.map(\.id)) == [1, 2])
        // Servers before the permission: every group but system ones.
        let legacy = try self.store(#"""
            "realm_user_groups": [
                {"id": 1, "name": "backend", "members": [2], "direct_subgroup_ids": []},
                {"id": 4, "name": "role:members", "members": [1], "direct_subgroup_ids": [],
                 "is_system_group": true}],
            """#)
        #expect(legacy.mentionableGroups.map(\.id) == [1])
    }

    // MARK: Highlighting

    @Test func mentionReaderFollowsGroupsAndTopicFlag() throws {
        let store = try store(groups)
        let html = #"""
            <p><span class="user-group-mention" data-user-group-id="2">@engineering</span> \#
            <span class="user-group-mention" data-user-group-id="3">@design</span> \#
            <span class="topic-mention">@topic</span></p>
            """#
        guard case .paragraph(let inlines) = ContentParser.parse(html: html).blocks.first
        else {
            Issue.record("expected a paragraph")
            return
        }
        let mentions = inlines.compactMap { node -> MentionNode? in
            if case .mention(let mention) = node { mention } else { nil }
        }
        #expect(mentions.count == 3)
        let plain = store.mentionReader(for: try message(flags: ["read", "mentioned"]))
        // Member through the subgroup chain; not of design; @topic only
        // with the server's flag.
        #expect(mentions.map { $0.addresses(plain) } == [true, false, false])
        let participant = store.mentionReader(
            for: try message(flags: ["topic_wildcard_mentioned"]))
        #expect(mentions.map { $0.addresses(participant) } == [true, false, true])
        // Joining design turns its pill on.
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "user_group", "op": "add_members", "group_id": 3, "user_ids": [1]}"#))
        let joined = store.mentionReader(for: try message(flags: []))
        #expect(mentions.map { $0.addresses(joined) } == [true, true, false])
    }

    // MARK: Unreads and notifications

    @Test func wildcardMentionsCountAsUnreadMentions() throws {
        let store = try store()
        try deliver(store, id: 100, flags: ["wildcard_mentioned", "stream_wildcard_mentioned"])
        try deliver(store, id: 101, flags: ["topic_wildcard_mentioned"])
        // Old servers send the legacy flag alone.
        try deliver(store, id: 102, flags: ["wildcard_mentioned"])
        try deliver(store, id: 103, flags: [])
        #expect(store.unreads.mentionIds == [100, 101, 102])
        #expect(store.unreads.dmAndMentionCount == 3)
        // Reading one clears its mention.
        try store.handleEvent(decodeEvent(
            Fixtures.flagsEventJSON(eventId: 200, op: "add", flag: "read", messages: [100])))
        #expect(store.unreads.mentionIds == [101, 102])
    }

    @Test func wildcardMentionsInMutedTopicsDontCount() throws {
        let store = try store()
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "user_topic", "stream_id": 10, "topic_name": "noise", "visibility_policy": 1}"#))
        try deliver(store, id: 100, topic: "noise", flags: ["stream_wildcard_mentioned"])
        #expect(store.unreads.mentionIds.isEmpty)
        #expect(store.unreads.totalCount == 1)
        // A direct (or group) mention there still does — the server's
        // `unread_msgs.mentions` rule.
        try deliver(store, id: 101, topic: "noise", flags: ["mentioned"])
        #expect(store.unreads.mentionIds == [101])
    }

    @Test func wildcardMentionsInMutedChannelsCountOnlyInUnmutedTopics() throws {
        let store = try store()
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "subscription", "op": "update", "stream_id": 10, "property": "is_muted", "value": true}"#))
        try store.handleEvent(decodeEvent(
            #"{"id": 2, "type": "user_topic", "stream_id": 10, "topic_name": "followed", "visibility_policy": 3}"#))
        try deliver(store, id: 100, flags: ["stream_wildcard_mentioned"])
        try deliver(store, id: 101, topic: "followed", flags: ["stream_wildcard_mentioned"])
        #expect(store.unreads.mentionIds == [101])
    }

    @Test func mentionsNarrowTakesWildcardFlags() throws {
        #expect(Narrow.mentions.containsMessage(
            try message(flags: ["stream_wildcard_mentioned"]), selfUserId: 1))
        #expect(Narrow.mentions.containsMessage(
            try message(flags: ["read", "topic_wildcard_mentioned"]), selfUserId: 1))
        #expect(Narrow.mentions.containsMessage(
            try message(flags: ["wildcard_mentioned"]), selfUserId: 1))
        #expect(!Narrow.mentions.containsMessage(
            try message(flags: ["read", "starred"]), selfUserId: 1))
    }

    @Test func wildcardNotificationsFollowTheSettings() throws {
        let wildcard = ["wildcard_mentioned", "stream_wildcard_mentioned"]
        // Unset everywhere: the server default (on).
        let defaults = try store()
        #expect(defaults.wildcardMentionsNotify == nil)
        #expect(defaults.isNotifyingMention(try message(), flags: wildcard))
        #expect(defaults.isNotifyingMention(try message(), flags: ["topic_wildcard_mentioned"]))
        #expect(defaults.isNotifyingMention(try message(), flags: ["mentioned"]))
        #expect(!defaults.isNotifyingMention(try message(), flags: []))

        // Off for the user: wildcards go quiet, direct mentions don't.
        let off = try store(userSettings: #"{"wildcard_mentions_notify": false}"#)
        #expect(off.wildcardMentionsNotify == false)
        #expect(!off.isNotifyingMention(try message(), flags: wildcard))
        #expect(off.isNotifyingMention(try message(), flags: wildcard + ["mentioned"]))
        // … unless the channel turns them back on.
        try off.handleEvent(decodeEvent(
            #"{"id": 1, "type": "subscription", "op": "update", "stream_id": 10, "property": "wildcard_mentions_notify", "value": true}"#))
        #expect(off.isNotifyingMention(try message(), flags: wildcard))
        // Null hands the channel back to the user-level setting.
        try off.handleEvent(decodeEvent(
            #"{"id": 2, "type": "subscription", "op": "update", "stream_id": 10, "property": "wildcard_mentions_notify", "value": null}"#))
        #expect(!off.isNotifyingMention(try message(), flags: wildcard))
        try off.handleEvent(decodeEvent(
            #"{"id": 3, "type": "user_settings", "op": "update", "property": "wildcard_mentions_notify", "value": true}"#))
        #expect(off.isNotifyingMention(try message(), flags: wildcard))

        // The channel's own setting beats the user's.
        let channelOff = try store(
            subscriptionExtra: #", "wildcard_mentions_notify": false"#,
            userSettings: #"{"wildcard_mentions_notify": true}"#)
        #expect(!channelOff.isNotifyingMention(try message(), flags: wildcard))

        // A muted topic silences wildcards whatever the settings say.
        let muted = try store()
        try muted.handleEvent(decodeEvent(
            #"{"id": 1, "type": "user_topic", "stream_id": 10, "topic_name": "noise", "visibility_policy": 1}"#))
        #expect(!muted.isNotifyingMention(try message(topic: "noise"), flags: wildcard))
        #expect(muted.isNotifyingMention(try message(topic: "noise"), flags: ["mentioned"]))
    }

    // MARK: Compose

    @Test func mentionMarkdown() {
        #expect(WildcardMention.all.markdown() == "@**all**")
        #expect(WildcardMention.topic.markdown() == "@**topic**")
        #expect(WildcardMention.channel.markdown(silent: true) == "@_**channel**")
        let group = UserGroup(id: 1, name: "backend team")
        #expect(group.mentionMarkdown() == "@*backend team*")
        #expect(group.mentionMarkdown(silent: true) == "@_*backend team*")
        let user = User(userId: 2, email: "o@example.com", fullName: "Other")
        #expect(user.mentionMarkdown() == "@**Other**")
        #expect(user.mentionMarkdown(silent: true) == "@_**Other**")
        // A DM thread has no channel or topic to address.
        #expect(WildcardMention.available(inChannel: true) == [.all, .everyone, .channel, .topic])
        #expect(WildcardMention.available(inChannel: false) == [.all, .everyone])
    }

    private func user(_ id: Int, _ name: String) -> User {
        User(userId: id, email: "u\(id)@example.com", fullName: name)
    }

    private func mentions(
        _ query: String, wildcards: [WildcardMention] = WildcardMention.allCases, limit: Int = 6
    ) -> (candidates: [ComposeRanking.MentionCandidate], silent: Bool) {
        ComposeRanking.topMentions(
            users: [user(1, "Allison"), user(2, "Tom Allen"), user(3, "Eve"), user(4, "Chan")],
            groups: [
                UserGroup(id: 1, name: "all-hands"), UserGroup(id: 2, name: "everyone-else"),
                UserGroup(id: 3, name: "topiary"),
            ],
            wildcards: wildcards, matching: query, limit: limit,
            conversationRecency: [:], dmRecency: [:])
    }

    @Test func typeaheadMixesPeopleGroupsAndWildcards() {
        // An exact wildcard leads; then prefix matches (people before
        // groups), then later-word matches.
        #expect(mentions("all").candidates == [
            .wildcard(.all), .user(user(1, "Allison")),
            .group(UserGroup(id: 1, name: "all-hands")), .user(user(2, "Tom Allen")),
        ])
        // Within a bucket the wildcard comes first, as on the web.
        #expect(mentions("ev").candidates == [
            .wildcard(.everyone), .user(user(3, "Eve")),
            .group(UserGroup(id: 2, name: "everyone-else")),
        ])
        #expect(mentions("topi").candidates == [
            .wildcard(.topic), .group(UserGroup(id: 3, name: "topiary")),
        ])
        // Wildcards complete from their first letters only.
        #expect(mentions("ll").candidates.contains(.wildcard(.all)) == false)
        // What the conversation doesn't offer stays out.
        #expect(mentions("topi", wildcards: [.all, .everyone]).candidates == [
            .group(UserGroup(id: 3, name: "topiary"))
        ])
        #expect(mentions("all", limit: 2).candidates == [
            .wildcard(.all), .user(user(1, "Allison")),
        ])
    }

    @Test func emptyQueryListsPeopleThenOneWildcard() {
        let result = mentions("", limit: 4)
        #expect(result.candidates == [
            .user(user(1, "Allison")), .user(user(4, "Chan")), .user(user(3, "Eve")),
            .wildcard(.all),
        ])
        #expect(!result.silent)
    }

    @Test func silentQueryOffersPeopleAndGroupsOnly() {
        let result = mentions("_all")
        #expect(result.silent)
        #expect(result.candidates == [
            .user(user(1, "Allison")), .group(UserGroup(id: 1, name: "all-hands")),
            .user(user(2, "Tom Allen")),
        ])
        let bare = mentions("_", limit: 2)
        #expect(bare.silent)
        #expect(bare.candidates == [.user(user(1, "Allison")), .user(user(4, "Chan"))])
    }
}
