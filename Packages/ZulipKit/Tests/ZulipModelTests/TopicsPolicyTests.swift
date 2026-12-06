import Foundation
import Testing
import ZulipAPI
import ZulipTestSupport
@testable import ZulipModel

struct EffectiveTopicsPolicyTests {
    @Test func realmDefaultPrefersTopicsPolicy() {
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: .allowEmptyTopic, mandatoryTopics: true, featureLevel: 400) == .allowEmptyTopic)
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: .disableEmptyTopic, mandatoryTopics: false, featureLevel: 400) == .disableEmptyTopic)
    }

    @Test func realmDefaultFallsBackToMandatoryTopics() {
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: nil, mandatoryTopics: false, featureLevel: 400) == .allowEmptyTopic)
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: nil, mandatoryTopics: true, featureLevel: 400) == .disableEmptyTopic)
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: nil, mandatoryTopics: nil, featureLevel: 400) == .disableEmptyTopic)
    }

    @Test func serversWithoutEmptyTopicsRequireATopic() {
        // Below FL 334 an empty topic lands in "(no topic)", not general chat.
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: nil, mandatoryTopics: false, featureLevel: 333) == .disableEmptyTopic)
        #expect(EffectiveTopicsPolicy.realmDefault(
            topicsPolicy: nil, mandatoryTopics: false, featureLevel: 334) == .allowEmptyTopic)
    }

    @Test func inheritTakesTheRealmDefault() {
        #expect(EffectiveTopicsPolicy.resolve(channel: .inherit, realm: .allowEmptyTopic) == .allowEmptyTopic)
        #expect(EffectiveTopicsPolicy.resolve(channel: nil, realm: .disableEmptyTopic) == .disableEmptyTopic)
    }

    @Test func channelPolicyOverridesTheRealm() {
        #expect(EffectiveTopicsPolicy.resolve(channel: .emptyTopicOnly, realm: .disableEmptyTopic) == .emptyTopicOnly)
        #expect(EffectiveTopicsPolicy.resolve(channel: .disableEmptyTopic, realm: .allowEmptyTopic) == .disableEmptyTopic)
        #expect(EffectiveTopicsPolicy.resolve(channel: .allowEmptyTopic, realm: .disableEmptyTopic) == .allowEmptyTopic)
    }

    @Test func generalChatOnlyIgnoresTheTypedTopic() {
        let policy = EffectiveTopicsPolicy.emptyTopicOnly
        #expect(policy.composeDestination(streamId: 5, typedTopic: "") == .topic(streamId: 5, topic: ""))
        #expect(policy.composeDestination(streamId: 5, typedTopic: "from the feed")
            == .topic(streamId: 5, topic: ""))
        #expect(!policy.allowsNamedTopics)
    }

    @Test func allowEmptyTopicSendsAnEmptyFieldToGeneralChat() {
        let policy = EffectiveTopicsPolicy.allowEmptyTopic
        #expect(policy.composeDestination(streamId: 5, typedTopic: "  ") == .topic(streamId: 5, topic: ""))
        #expect(policy.composeDestination(streamId: 5, typedTopic: " lunch ")
            == .topic(streamId: 5, topic: "lunch"))
    }

    @Test func disableEmptyTopicRequiresATopic() {
        let policy = EffectiveTopicsPolicy.disableEmptyTopic
        #expect(policy.composeDestination(streamId: 5, typedTopic: "") == nil)
        #expect(policy.composeDestination(streamId: 5, typedTopic: "lunch")
            == .topic(streamId: 5, topic: "lunch"))
    }
}

@MainActor
struct StoreTopicsPolicyTests {
    private func makePolicyStore(
        realmFields: String = "", channelFields: String = "", featureLevel: Int = 400,
        transport: FakeTransport = FakeTransport(defaultResponse: .hang)
    ) throws -> PerAccountStore {
        let account = Account(
            realmURL: URL(string: "https://test.example")!, email: "self@example.com", userId: 1)
        let snapshot = try ZulipJSON.decoder.decode(
            InitialSnapshot.self,
            from: Data(Fixtures.registerJSON(
                queueId: "q1", featureLevel: featureLevel, realmFields: realmFields,
                channelFields: channelFields).utf8))
        let connection = ApiConnection(
            realmURL: account.realmURL, email: account.email, apiKey: "key",
            transport: transport)
        return PerAccountStore(account: account, connection: connection, snapshot: snapshot)
    }

    @Test func olderServerRequiresTopics() throws {
        let store = try makePolicyStore()
        #expect(store.topicsPolicy(streamId: 10) == .disableEmptyTopic)
    }

    @Test func channelInheritsTheRealmDefault() throws {
        let store = try makePolicyStore(
            realmFields: #""realm_topics_policy": "allow_empty_topic","#,
            channelFields: #""topics_policy": "inherit","#)
        #expect(store.topicsPolicy(streamId: 10) == .allowEmptyTopic)
    }

    @Test func streamUpdateChangesTheChannelPolicy() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "inherit","#)
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "stream", "op": "update", "stream_id": 10, "name": "general", "property": "topics_policy", "value": "empty_topic_only"}"#))
        #expect(store.channels[10]?.topicsPolicy == .emptyTopicOnly)
        #expect(store.subscriptions[10]?.topicsPolicy == .emptyTopicOnly)
        #expect(store.topicsPolicy(streamId: 10) == .emptyTopicOnly)
    }

    @Test func realmUpdateChangesInheritingChannels() throws {
        let store = try makePolicyStore(
            realmFields: #""realm_topics_policy": "disable_empty_topic","#,
            channelFields: #""topics_policy": "inherit","#)
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "realm", "op": "update_dict", "property": "default", "data": {"topics_policy": "allow_empty_topic"}}"#))
        #expect(store.topicsPolicy(streamId: 10) == .allowEmptyTopic)
    }

    @Test func legacyMandatoryTopicsEventStillApplies() throws {
        let store = try makePolicyStore(realmFields: #""realm_mandatory_topics": true,"#)
        #expect(store.topicsPolicy(streamId: 10) == .disableEmptyTopic)
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "realm", "op": "update", "property": "mandatory_topics", "value": false}"#))
        #expect(store.topicsPolicy(streamId: 10) == .allowEmptyTopic)
    }

    @Test func olderServerWithOptionalTopicsStillRequiresOne() throws {
        let store = try makePolicyStore(
            realmFields: #""realm_mandatory_topics": false,"#, featureLevel: 300)
        #expect(store.topicsPolicy(streamId: 10) == .disableEmptyTopic)
    }

    @Test func subscriptionPolicyAppliesWhenTheChannelIsUnknown() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "empty_topic_only","#)
        store.channels[10] = nil
        #expect(store.topicsPolicy(streamId: 10) == .emptyTopicOnly)
    }

    @Test func namedTopicSendsToGeneralChatInGeneralChatOnlyChannel() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "empty_topic_only","#)
        store.send("hello", to: .topic(streamId: 10, topic: "carried over"))
        #expect(store.outbox.last?.destination == .topic(streamId: 10, topic: ""))
    }

    @Test func namedTopicSendsAsIsElsewhere() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "allow_empty_topic","#)
        store.send("hello", to: .topic(streamId: 10, topic: "lunch"))
        #expect(store.outbox.last?.destination == .topic(streamId: 10, topic: "lunch"))
    }

    @Test func retryMovesAFailedTopicSendToGeneralChat() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "inherit","#)
        store.send("hello", to: .topic(streamId: 10, topic: "old topic"))
        let localId = try #require(store.outbox.last?.id)
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "stream", "op": "update", "stream_id": 10, "name": "general", "property": "topics_policy", "value": "empty_topic_only"}"#))
        store.retrySend(localId)
        #expect(store.outbox.last?.destination == .topic(streamId: 10, topic: ""))
    }

    @Test func queuedResendMovesToGeneralChat() async throws {
        // An offline-queued send resends through the flush, not retrySend:
        // a policy change while it waited still sends it to general chat.
        let transport = FakeTransport(defaultResponse: .networkError)
        let store = try makePolicyStore(
            channelFields: #""topics_policy": "empty_topic_only","#, transport: transport)
        store.outbox.append(OutboxMessage(
            id: "queued-1", destination: .topic(streamId: 10, topic: "old topic"),
            content: "hello", timestamp: 0, state: .sending))
        await store.performSend(localId: "queued-1")
        #expect(store.outbox.first?.destination == .topic(streamId: 10, topic: ""))
        let sent = try #require(transport.requests.last { $0.path.hasSuffix("/messages") })
        // `formValue` can't read an empty value: look for the bare pair.
        #expect(sent.body?.split(separator: "&").contains("topic=") == true)
    }

    @Test func requiredTopicSendIsLeftAlone() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "disable_empty_topic","#)
        store.send("hello", to: .topic(streamId: 10, topic: "lunch"))
        #expect(store.outbox.last?.destination == .topic(streamId: 10, topic: "lunch"))
    }

    @Test func generalChatOnlyChannelHidesItsTopics() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "empty_topic_only","#)
        #expect(!store.showsTopics(streamId: 10))
        #expect(store.topicLabel(streamId: 10, topic: "") == nil)
    }

    @Test func otherChannelsLabelTheirTopics() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "allow_empty_topic","#)
        #expect(store.showsTopics(streamId: 10))
        #expect(store.topicLabel(streamId: 10, topic: "") == "general chat")
        #expect(store.topicLabel(streamId: 10, topic: "✔ lunch") == "lunch")
    }

    @Test func topicDisplayFollowsAPolicyChange() throws {
        let store = try makePolicyStore(channelFields: #""topics_policy": "inherit","#)
        #expect(store.topicLabel(streamId: 10, topic: "") == "general chat")
        try store.handleEvent(decodeEvent(
            #"{"id": 1, "type": "stream", "op": "update", "stream_id": 10, "name": "general", "property": "topics_policy", "value": "empty_topic_only"}"#))
        #expect(store.topicLabel(streamId: 10, topic: "") == nil)
    }
}
