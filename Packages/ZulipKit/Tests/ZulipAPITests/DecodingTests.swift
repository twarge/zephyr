import Foundation
import Testing
import ZulipTestSupport
@testable import ZulipAPI

struct MessageDecodingTests {
    @Test func channelMessage() throws {
        let message = try ZulipJSON.decoder.decode(
            Message.self, from: Data(Fixtures.channelMessageJSON(id: 7, flags: ["read"]).utf8))
        #expect(message.id == 7)
        #expect(message.type == .stream)
        #expect(message.topic == "greetings")
        #expect(message.displayRecipient == .channelName("general"))
        #expect(message.flags == ["read"])
    }

    @Test func dmMessage() throws {
        let message = try ZulipJSON.decoder.decode(
            Message.self, from: Data(Fixtures.dmMessageJSON(id: 8, recipientIds: [1, 2]).utf8))
        #expect(message.type == .private)
        guard case .users(let recipients) = message.displayRecipient else {
            Issue.record("expected users recipient")
            return
        }
        #expect(recipients.map(\.id) == [1, 2])
    }

    @Test func initialSnapshot() throws {
        let snapshot = try ZulipJSON.decoder.decode(
            InitialSnapshot.self, from: Data(Fixtures.registerJSON(queueId: "q1").utf8))
        #expect(snapshot.queueId == "q1")
        #expect(snapshot.lastEventId == -1)
        #expect(snapshot.realmUsers?.count == 2)
        #expect(snapshot.streams?.first?.name == "general")
        #expect(snapshot.unreadMsgs?.count == 0)
        #expect(snapshot.userSettings == nil)
    }

    @Test func initialSnapshotUserSettings() throws {
        let snapshot = try ZulipJSON.decoder.decode(
            InitialSnapshot.self,
            from: Data(Fixtures.registerJSON(
                queueId: "q1",
                userSettings: #"{"enter_sends": true, "twenty_four_hour_time": false, "emojiset": "google"}"#
            ).utf8))
        #expect(snapshot.userSettings?.enterSends == true)
    }

    @Test func serverSettingsRealmURLFallback() throws {
        let modern = try ZulipJSON.decoder.decode(
            ServerSettings.self, from: Data(Fixtures.serverSettingsJSON().utf8))
        #expect(modern.realmURL?.absoluteString == "https://test.example")

        let legacy = try ZulipJSON.decoder.decode(
            ServerSettings.self,
            from: Data(#"{"zulip_version": "9.0", "realm_uri": "https://old.example"}"#.utf8))
        #expect(legacy.realmURL?.absoluteString == "https://old.example")
        #expect(legacy.zulipFeatureLevel == nil)
    }
}

struct EventDecodingTests {
    private func decodeEvents(_ json: String) throws -> [Event] {
        try ZulipJSON.decoder.decode(GetEventsResult.self, from: Data(json.utf8)).events
    }

    @Test func messageEvent() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                Fixtures.messageEventJSON(
                    eventId: 3,
                    message: Fixtures.channelMessageJSON(id: 100),
                    flags: ["mentioned"]),
            ]))
        #expect(events.count == 1)
        #expect(events[0].id == 3)
        guard case .message(let e) = events[0].kind else {
            Issue.record("expected message event")
            return
        }
        #expect(e.message.id == 100)
        #expect(e.flags == ["mentioned"])
    }

    @Test func userGroupEvents() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"""
                {"id": 1, "type": "user_group", "op": "add", "group": {
                    "id": 2, "name": "backend", "description": "Backend team",
                    "members": [12], "direct_subgroup_ids": [5], "is_system_group": false,
                    "creator_id": 9, "date_created": 1717484476, "deactivated": false,
                    "can_mention_group": 11, "can_manage_group": 16}}
                """#,
                #"""
                {"id": 2, "type": "user_group", "op": "update", "group_id": 2,
                 "data": {"name": "server", "deactivated": true,
                          "can_mention_group": {"direct_members": [4], "direct_subgroups": [7]}}}
                """#,
                #"{"id": 3, "type": "user_group", "op": "add_members", "group_id": 2, "user_ids": [10]}"#,
                #"{"id": 4, "type": "user_group", "op": "remove_members", "group_id": 2, "user_ids": [10]}"#,
                #"{"id": 5, "type": "user_group", "op": "add_subgroups", "group_id": 2, "direct_subgroup_ids": [6]}"#,
                #"{"id": 6, "type": "user_group", "op": "remove_subgroups", "group_id": 2, "direct_subgroup_ids": [6]}"#,
                #"{"id": 7, "type": "user_group", "op": "remove", "group_id": 2}"#,
            ]))
        guard case .userGroupAdd(let group) = events[0].kind else {
            Issue.record("expected user_group/add")
            return
        }
        #expect(group == UserGroup(
            id: 2, name: "backend", description: "Backend team", members: [12],
            directSubgroupIds: [5], isSystemGroup: false, deactivated: false,
            canMentionGroup: .group(11)))
        guard case .userGroupUpdate(let update) = events[1].kind else {
            Issue.record("expected user_group/update")
            return
        }
        #expect(update.groupId == 2)
        #expect(update.name == "server")
        #expect(update.description == nil)
        #expect(update.deactivated == true)
        #expect(update.canMentionGroup == .anonymous(members: [4], subgroups: [7]))
        guard case .userGroupAddMembers(2, [10]) = events[2].kind,
              case .userGroupRemoveMembers(2, [10]) = events[3].kind,
              case .userGroupAddSubgroups(2, [6]) = events[4].kind,
              case .userGroupRemoveSubgroups(2, [6]) = events[5].kind,
              case .userGroupRemove(2) = events[6].kind else {
            Issue.record("expected the member, subgroup and remove events")
            return
        }
    }

    @Test func userGroupDecodesLeniently() throws {
        // Only the id is required; servers before Zulip 8/10 lack the
        // mention permission and the deactivated marker.
        let group = try ZulipJSON.decoder.decode(UserGroup.self, from: Data(#"{"id": 4}"#.utf8))
        #expect(group == UserGroup(id: 4))
        #expect(group.name.isEmpty)
    }

    @Test func mentionFlags() throws {
        func message(_ flags: [String]?) throws -> Message {
            try ZulipJSON.decoder.decode(
                Message.self, from: Data(Fixtures.channelMessageJSON(id: 1, flags: flags).utf8))
        }
        #expect(try !message(nil).isMentioned)
        #expect(try !message(["read", "starred"]).isMentioned)
        #expect(try message(["mentioned"]).isMentioned)
        // The legacy flag and its Zulip 8 (FL 224) successors.
        #expect(try message(["read", "wildcard_mentioned"]).isMentioned)
        #expect(try message(["stream_wildcard_mentioned"]).isMentioned)
        #expect(try message(["topic_wildcard_mentioned"]).isMentioned)
    }

    @Test func heartbeatAndFlags() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                Fixtures.heartbeatJSON(eventId: 4),
                Fixtures.flagsEventJSON(eventId: 5, op: "add", flag: "read", messages: [100, 101]),
            ]))
        guard case .heartbeat = events[0].kind else {
            Issue.record("expected heartbeat")
            return
        }
        guard case .updateMessageFlags(let e) = events[1].kind else {
            Issue.record("expected flags event")
            return
        }
        #expect(e.op == "add")
        #expect(e.flag == "read")
        #expect(e.messages == [100, 101])
        #expect(e.all == false)
    }

    @Test func unknownEventTypeIsForwardCompatible() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"{"id": 9, "type": "presence", "user_id": 2}"#,
                #"{"id": 10, "type": "realm_user", "op": "add", "person": {"user_id": 5, "email": "new@example.com", "full_name": "New", "is_bot": false}}"#,
            ]))
        guard case .unexpected(let type, _) = events[0].kind else {
            Issue.record("expected unexpected event")
            return
        }
        #expect(type == "presence")
        guard case .realmUserAdd(let user) = events[1].kind else {
            Issue.record("expected realm_user add")
            return
        }
        #expect(user.userId == 5)
    }

    @Test func userSettingsUpdateEvent() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"{"id": 13, "type": "user_settings", "op": "update", "property": "enter_sends", "value": true}"#,
                #"{"id": 14, "type": "user_settings", "op": "update", "property": "default_language", "value": "fr", "language_name": "French"}"#,
            ]))
        guard case .userSettingsUpdate(let enterSends) = events[0].kind,
              case .userSettingsUpdate(let language) = events[1].kind
        else {
            Issue.record("expected user_settings update events")
            return
        }
        #expect(enterSends.property == "enter_sends")
        #expect(enterSends.boolValue == true)
        #expect(language.property == "default_language")
        #expect(language.boolValue == nil)
    }

    @Test func urlEmbedDataEvent() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"{"id": 12, "type": "url_embed_data", "content": "see https://example.com", "rendered_content": "<p>see</p><div class=\"message_embed\"></div>"}"#,
            ]))
        guard case .urlEmbedData(let e) = events[0].kind else {
            Issue.record("expected url_embed_data event")
            return
        }
        #expect(e.content == "see https://example.com")
        #expect(e.renderedContent == #"<p>see</p><div class="message_embed"></div>"#)
    }

    @Test func malformedKnownEventThrows() {
        // A known type with a broken payload must throw (crunchy shell):
        // the sync layer turns this into a store rebuild.
        #expect(throws: (any Error).self) {
            try decodeEvents(
                Fixtures.eventsJSON([#"{"id": 11, "type": "message", "message": {"id": "oops"}}"#]))
        }
    }
}

struct RouteRequestTests {
    @Test func registerQueueRequest() async throws {
        let transport = FakeTransport(script: [.json(Fixtures.registerJSON(queueId: "q9"))])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        let result = try await connection.registerQueue(idleQueueTimeoutSeconds: 3600)
        #expect(result.snapshot.queueId == "q9")

        let request = try #require(transport.requests.first)
        #expect(request.method == "POST")
        #expect(request.path == "/api/v1/register")
        #expect(request.formValue("apply_markdown") == "true")
        let capabilities = try #require(request.formValue("client_capabilities"))
        #expect(capabilities.contains("\"empty_topic_name\":true"))
        #expect(capabilities.contains("\"bulk_message_deletion\":true"))
        #expect(capabilities.contains("\"user_settings_object\":true"))
        // The Return-sends preference: fetched, and followed live.
        #expect(request.formValue("fetch_event_types")?.contains(#""user_settings""#) == true)
        #expect(request.formValue("event_types")?.contains(#""user_settings""#) == true)
        #expect(request.headers["Authorization"]?.hasPrefix("Basic ") == true)
        // Feature level unknown (nil) → idle_queue_timeout must be omitted.
        #expect(request.formValue("idle_queue_timeout") == nil)
    }

    @Test func absoluteMediaRequestAuthScopedToRealm() {
        let connection = ApiConnection(
            realmURL: URL(string: "https://Chat.Example.com")!,
            email: "self@example.com", apiKey: "key")
        let own = connection.authorizedURLRequest(
            url: URL(string: "https://chat.example.com/user_uploads/2/ab/x.pdf")!)
        #expect(own.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
        let foreign = connection.authorizedURLRequest(
            url: URL(string: "https://files.example.com/x.pdf")!)
        #expect(foreign.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func idleQueueTimeoutGatedByFeatureLevel() async throws {
        let transport = FakeTransport(script: [.json(Fixtures.registerJSON(queueId: "q1"))])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        connection.featureLevel = 481
        _ = try await connection.registerQueue(idleQueueTimeoutSeconds: 3600)
        #expect(transport.requests.first?.formValue("idle_queue_timeout") == "3600")
    }

    @Test func updateSettingsRequest() async throws {
        let transport = FakeTransport(script: [.json(#"{"result": "success", "msg": ""}"#)])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        try await connection.updateSettings(enterSends: false)
        let request = try #require(transport.requests.first)
        #expect(request.method == "PATCH")
        #expect(request.path == "/api/v1/settings")
        #expect(request.formValue("enter_sends") == "false")
    }

    @Test func urlEmbedDataEventsGatedByFeatureLevel() async throws {
        let transport = FakeTransport(script: [
            .json(Fixtures.registerJSON(queueId: "q1")),
            .json(Fixtures.registerJSON(queueId: "q2")),
        ])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        connection.featureLevel = ApiConnection.previewEmbedsFeatureLevel - 1
        _ = try await connection.registerQueue()
        connection.featureLevel = ApiConnection.previewEmbedsFeatureLevel
        _ = try await connection.registerQueue()
        let older = try #require(transport.requests[0].formValue("event_types"))
        let newer = try #require(transport.requests[1].formValue("event_types"))
        #expect(!older.contains("url_embed_data"))
        #expect(newer.contains(#""url_embed_data""#))
        #expect(newer.contains(#""message""#))
    }

    @Test func renderMessageAsksForLinkPreviewsOnZulip13() async throws {
        let rendered = #"{"result": "success", "msg": "", "rendered": "<p>hi</p>"}"#
        let transport = FakeTransport(script: [.json(rendered), .json(rendered)])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        connection.featureLevel = ApiConnection.previewEmbedsFeatureLevel - 1
        #expect(try await connection.renderMessage(content: "hi") == "<p>hi</p>")
        connection.featureLevel = ApiConnection.previewEmbedsFeatureLevel
        _ = try await connection.renderMessage(content: "hi")
        #expect(transport.requests[0].path == "/api/v1/messages/render")
        #expect(transport.requests[0].formValue("content") == "hi")
        #expect(transport.requests[0].formValue("populate_url_embed_data") == nil)
        #expect(transport.requests[1].formValue("populate_url_embed_data") == "true")
    }

    @Test func getEventsRequest() async throws {
        let transport = FakeTransport(script: [.json(Fixtures.eventsJSON([]))])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        _ = try await connection.getEvents(queueId: "q1", lastEventId: 42)
        let request = try #require(transport.requests.first)
        #expect(request.method == "GET")
        #expect(request.path == "/api/v1/events")
        #expect(request.queryValue("queue_id") == "q1")
        #expect(request.queryValue("last_event_id") == "42")
        #expect(request.queryValue("dont_block") == nil)
    }

    @Test func narrowEncoding() async throws {
        let transport = FakeTransport(script: [.json(Fixtures.getMessagesJSON([]))])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        _ = try await connection.getMessages(
            anchor: .firstUnread, numBefore: 50, numAfter: 50,
            narrow: [NarrowElement("channel", .int(10)), NarrowElement("topic", .string("hi +1"))])
        let request = try #require(transport.requests.first)
        #expect(request.queryValue("anchor") == "first_unread")
        let narrow = try #require(request.queryValue("narrow"))
        #expect(narrow.contains(#""operator":"channel""#))
        #expect(narrow.contains(#""operand":10"#))
        #expect(narrow.contains("hi +1"))
    }

    @Test func dateAnchorSendsAnchorDate() async throws {
        let transport = FakeTransport(script: [
            .json(Fixtures.getMessagesJSON([], anchor: 101))
        ])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        connection.featureLevel = ApiConnection.anchorDateFeatureLevel
        // Midnight Dec 1 in New York (UTC−5).
        let midnight = Date(timeIntervalSince1970: 1_764_565_200)
        let result = try await connection.getMessages(
            anchor: .date(midnight), numBefore: 50, numAfter: 50,
            narrow: [NarrowElement("channel", .int(10))])
        #expect(result.anchor == 101)
        let request = try #require(transport.requests.first)
        #expect(request.queryValue("anchor") == "date")
        // A numeric offset, never "Z" (older Pythons can't parse it).
        #expect(request.queryValue("anchor_date") == "2025-12-01T05:00:00+00:00")
    }

    @Test func dateAnchorFallsBackToNewestBelowFeatureLevel() async throws {
        let transport = FakeTransport(script: [.json(Fixtures.getMessagesJSON([]))])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        connection.featureLevel = ApiConnection.anchorDateFeatureLevel - 1
        _ = try await connection.getMessages(
            anchor: .date(Date(timeIntervalSince1970: 1_764_565_200)),
            numBefore: 50, numAfter: 50)
        let request = try #require(transport.requests.first)
        #expect(request.queryValue("anchor") == "newest")
        #expect(request.queryValue("anchor_date") == nil)
    }

    @Test func apiErrorMapping() async throws {
        let transport = FakeTransport(script: [
            .json(Fixtures.errorJSON(code: "BAD_EVENT_QUEUE_ID"), status: 400)
        ])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        await #expect {
            _ = try await connection.getEvents(queueId: "dead", lastEventId: -1)
        } throws: { error in
            (error as? ApiError)?.isBadEventQueueId == true
        }
    }

    @Test func malformedSuccessResponseIsTypedError() async throws {
        let transport = FakeTransport(script: [.json(#"{"result": "success", "events": "nope"}"#)])
        let connection = ApiConnection(
            realmURL: URL(string: "https://test.example")!,
            email: "self@example.com", apiKey: "key", transport: transport)
        await #expect {
            _ = try await connection.getEvents(queueId: "q1", lastEventId: -1)
        } throws: { error in
            (error as? ApiError)?.isMalformedResponse == true
        }
    }
}
