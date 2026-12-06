import Foundation
import ZulipAPI

/// What a channel accepts once `inherit` is resolved against the
/// organization default: named topics, the empty "general chat" topic,
/// or both.
public enum EffectiveTopicsPolicy: Sendable, Hashable {
    /// Named topics and general chat.
    case allowEmptyTopic
    /// Named topics only: a topic is required.
    case disableEmptyTopic
    /// General chat only: no named topics.
    case emptyTopicOnly

    /// The organization default. Servers below FL 392 send only the
    /// boolean `mandatory_topics`; with neither, a topic is required.
    /// Below FL 334 there is no empty topic to send to (the server files
    /// it under "(no topic)"), so a topic is required there too.
    public static func realmDefault(
        topicsPolicy: TopicsPolicy?, mandatoryTopics: Bool?, featureLevel: Int
    ) -> EffectiveTopicsPolicy {
        switch topicsPolicy {
        case .allowEmptyTopic: return .allowEmptyTopic
        case .disableEmptyTopic: return .disableEmptyTopic
        // Not valid realm values; read them as the safe default.
        case .inherit, .emptyTopicOnly: return .disableEmptyTopic
        case nil:
            guard let mandatoryTopics,
                  featureLevel >= ApiConnection.emptyTopicFeatureLevel
            else { return .disableEmptyTopic }
            return mandatoryTopics ? .disableEmptyTopic : .allowEmptyTopic
        }
    }

    /// A channel's policy: its own, or `realm` for `inherit` (and for
    /// servers that don't send one).
    public static func resolve(
        channel: TopicsPolicy?, realm: EffectiveTopicsPolicy
    ) -> EffectiveTopicsPolicy {
        switch channel {
        case .allowEmptyTopic: .allowEmptyTopic
        case .disableEmptyTopic: .disableEmptyTopic
        case .emptyTopicOnly: .emptyTopicOnly
        case .inherit, nil: realm
        }
    }

    public var allowsNamedTopics: Bool { self != .emptyTopicOnly }
    public var allowsEmptyTopic: Bool { self != .disableEmptyTopic }

    /// Where a channel compose with `typedTopic` in its topic field sends:
    /// general chat when the channel takes only that (whatever was typed)
    /// or when the field is empty and general chat is allowed; nil when a
    /// topic is required and none was typed.
    public func composeDestination(streamId: Int, typedTopic: String) -> SendDestination? {
        if self == .emptyTopicOnly {
            return .topic(streamId: streamId, topic: "")
        }
        let topic = typedTopic.trimmingCharacters(in: .whitespaces)
        if topic.isEmpty {
            return allowsEmptyTopic ? .topic(streamId: streamId, topic: "") : nil
        }
        return .topic(streamId: streamId, topic: topic)
    }
}

extension PerAccountStore {
    /// The organization default for channels set to `inherit`.
    public var realmTopicsPolicy: EffectiveTopicsPolicy {
        .realmDefault(
            topicsPolicy: realmTopicsPolicySetting, mandatoryTopics: realmMandatoryTopics,
            featureLevel: zulipFeatureLevel)
    }

    /// What `streamId` accepts: its own policy (from the channel, else the
    /// subscription), with `inherit` taking the organization default.
    public func topicsPolicy(streamId: Int) -> EffectiveTopicsPolicy {
        .resolve(
            channel: channels[streamId]?.topicsPolicy ?? subscriptions[streamId]?.topicsPolicy,
            realm: realmTopicsPolicy)
    }

    /// `destination` as the server will take it: a named topic in a
    /// general-chat-only channel (a draft, a reply, a topic view opened
    /// before the policy changed) goes to general chat instead.
    public func sendableDestination(_ destination: SendDestination) -> SendDestination {
        guard case .topic(let streamId, let topic) = destination, !topic.isEmpty,
              topicsPolicy(streamId: streamId) == .emptyTopicOnly
        else { return destination }
        return .topic(streamId: streamId, topic: "")
    }
}

extension PerAccountStore {
    /// Whether `streamId`'s conversations are shown by topic. A
    /// general-chat-only channel has one conversation, and it is shown as
    /// the channel itself: no topic headers, rows or names.
    public func showsTopics(streamId: Int) -> Bool {
        topicsPolicy(streamId: streamId).allowsNamedTopics
    }

    /// The topic part of a channel conversation's title ("general chat"
    /// for the empty topic), or nil where the channel hides its topics and
    /// the channel name alone is the title.
    public func topicLabel(streamId: Int, topic: String) -> String? {
        guard showsTopics(streamId: streamId) else { return nil }
        let display = TopicName.displayName(topic)
        return display.isEmpty ? "general chat" : display
    }
}
