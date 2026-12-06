import Foundation
import Testing
import ZulipTestSupport
@testable import ZulipAPI

struct TopicsPolicyDecodingTests {
    private func snapshot(realmFields: String = "", channelFields: String = "") throws -> InitialSnapshot {
        try ZulipJSON.decoder.decode(
            InitialSnapshot.self,
            from: Data(Fixtures.registerJSON(
                queueId: "q1", realmFields: realmFields, channelFields: channelFields).utf8))
    }

    private func decodeEvents(_ json: String) throws -> [Event] {
        try ZulipJSON.decoder.decode(GetEventsResult.self, from: Data(json.utf8)).events
    }

    @Test func channelAndRealmPoliciesDecode() throws {
        let snapshot = try snapshot(
            realmFields: #""realm_topics_policy": "allow_empty_topic", "realm_mandatory_topics": false,"#,
            channelFields: #""topics_policy": "empty_topic_only","#)
        #expect(snapshot.realmTopicsPolicy == .allowEmptyTopic)
        #expect(snapshot.realmMandatoryTopics == false)
        #expect(snapshot.streams?.first?.topicsPolicy == .emptyTopicOnly)
        #expect(snapshot.subscriptions?.first?.topicsPolicy == .emptyTopicOnly)
    }

    @Test func everyChannelPolicyValueDecodes() throws {
        for (raw, policy) in [
            ("inherit", TopicsPolicy.inherit), ("allow_empty_topic", .allowEmptyTopic),
            ("disable_empty_topic", .disableEmptyTopic), ("empty_topic_only", .emptyTopicOnly),
        ] {
            let snapshot = try snapshot(channelFields: #""topics_policy": "\#(raw)","#)
            #expect(snapshot.streams?.first?.topicsPolicy == policy)
        }
    }

    @Test func olderServersOmitThePolicies() throws {
        let snapshot = try snapshot()
        #expect(snapshot.realmTopicsPolicy == nil)
        #expect(snapshot.realmMandatoryTopics == nil)
        #expect(snapshot.streams?.first?.topicsPolicy == nil)
    }

    @Test func unknownPolicyReadsAsInherit() throws {
        let snapshot = try snapshot(channelFields: #""topics_policy": "named_topics_only_on_fridays","#)
        #expect(snapshot.streams?.first?.topicsPolicy == .inherit)
    }

    @Test func realmUpdateEventsCarryTheDefault() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"{"id": 1, "type": "realm", "op": "update_dict", "property": "default", "data": {"topics_policy": "disable_empty_topic", "name": "Renamed"}}"#,
                #"{"id": 2, "type": "realm", "op": "update", "property": "mandatory_topics", "value": true}"#,
                #"{"id": 3, "type": "realm", "op": "update", "property": "name", "value": "Other"}"#,
                #"{"id": 4, "type": "realm", "op": "update_dict", "property": "default", "data": {"allow_message_editing": true}}"#,
            ]))
        let updates: [RealmUpdateEvent] = events.compactMap {
            if case .realmUpdate(let e) = $0.kind { e } else { nil }
        }
        #expect(updates == [
            RealmUpdateEvent(topicsPolicy: .disableEmptyTopic),
            RealmUpdateEvent(mandatoryTopics: true),
            RealmUpdateEvent(),
            RealmUpdateEvent(),
        ])
    }

    @Test func malformedRealmSettingsAreSkipped() throws {
        // A mistyped value in `data` drops the settings, not the event batch.
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"{"id": 1, "type": "realm", "op": "update_dict", "property": "default", "data": {"topics_policy": 3}}"#,
                #"{"id": 2, "type": "realm", "op": "deactivated", "realm_id": 1}"#,
            ]))
        #expect(events.count == 2)
        guard case .realmUpdate(let e) = events[0].kind else {
            Issue.record("expected realm update")
            return
        }
        #expect(e == RealmUpdateEvent())
    }

    @Test func streamUpdateCarriesChannelPolicy() throws {
        let events = try decodeEvents(
            Fixtures.eventsJSON([
                #"{"id": 1, "type": "stream", "op": "update", "stream_id": 10, "name": "general", "property": "topics_policy", "value": "empty_topic_only"}"#,
            ]))
        guard case .streamUpdate(let e) = events[0].kind else {
            Issue.record("expected stream update")
            return
        }
        #expect(e.property == "topics_policy")
        #expect(e.stringValue == "empty_topic_only")
    }

    @Test func registerSubscribesToRealmEvents() {
        #expect(ApiConnection.subscribedEventTypes.contains("realm"))
        #expect(ApiConnection.fetchedEventTypes.contains("realm"))
    }
}
