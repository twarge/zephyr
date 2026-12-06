import Foundation

/// The client capabilities we declare on /register — zulip-flutter's set.
/// The types in our models assume these settings (e.g. optional `avatarUrl`).
public struct ClientCapabilities: Encodable, Sendable {
    public var notificationSettingsNull = true
    public var bulkMessageDeletion = true
    public var userAvatarUrlFieldOptional = true
    public var streamTypingNotifications = true
    public var userSettingsObject = true
    public var includeDeactivatedGroups = true
    public var emptyTopicName = true
    public var individualEmojiChanges = true

    public init() {}
}

public struct GetEventsResult: Decodable, Sendable {
    public var events: [Event]
}

extension ApiConnection {
    /// The event types this client consumes; filtering both lists shrinks the
    /// register response dramatically on large realms (docs: "often saves 90%
    /// of bandwidth"). Extend both as the app grows.
    public static let subscribedEventTypes = [
        "message", "update_message", "delete_message", "update_message_flags",
        "reaction", "typing", "realm_user", "subscription", "stream",
        "channel_folder", "realm_emoji", "submessage", "user_topic", "drafts", "heartbeat",
        "user_settings", "user_group", "realm",
    ]

    /// Event types only requested from servers new enough to know them
    /// (registerQueue filters by feature level).
    static let reminderEventTypes = ["reminder", "reminders"]
    /// Reminders arrived with Zulip Server 11.
    public static let remindersFeatureLevel = 344
    /// Empty-string ("general chat") topics, with the `empty_topic_name`
    /// capability (Zulip 10). Older servers file an empty topic under
    /// "(no topic)".
    public static let emptyTopicFeatureLevel = 334
    /// Compose-preview link previews (`previewEmbedsFeatureLevel`).
    static let previewEmbedEventTypes = ["url_embed_data"]
    public static let fetchedEventTypes = [
        "realm", "realm_user", "stream", "subscription", "message",
        "update_message_flags", "recent_private_conversations", "channel_folders",
        "realm_emoji", "user_topic", "drafts", "starred_messages", "user_settings",
        "realm_user_groups",
    ]

    /// POST /register — creates the event queue and returns the initial
    /// snapshot. `apply_markdown: true` (content arrives as rendered HTML).
    /// The response can be tens of megabytes on large realms even filtered,
    /// hence the long timeout. The raw bytes ride along for the warm-launch
    /// snapshot cache.
    public func registerQueue(
        idleQueueTimeoutSeconds: Int? = nil
    ) async throws -> (snapshot: InitialSnapshot, rawData: Data) {
        var eventTypes = Self.subscribedEventTypes
        if (featureLevel ?? 0) >= Self.remindersFeatureLevel {
            eventTypes += Self.reminderEventTypes
        }
        if (featureLevel ?? 0) >= Self.previewEmbedsFeatureLevel {
            eventTypes += Self.previewEmbedEventTypes
        }
        var params: [Param] = [
            Param("apply_markdown", "true"),
            Param("client_gravatar", "false"),
            Param("client_capabilities", try ZulipJSON.encodeString(ClientCapabilities())),
            Param("event_types", try ZulipJSON.encodeString(eventTypes)),
            Param("fetch_event_types", try ZulipJSON.encodeString(Self.fetchedEventTypes)),
        ]
        if let idleQueueTimeoutSeconds, (featureLevel ?? 0) >= 481 {
            params.append(Param("idle_queue_timeout", String(idleQueueTimeoutSeconds)))
        }
        let data = try await send(
            ApiRequest(method: .post, path: "/api/v1/register", params: params, timeout: 300))
        do {
            return (try ZulipJSON.decoder.decode(InitialSnapshot.self, from: data), data)
        } catch {
            throw ApiError(
                httpStatus: 200, code: ApiError.malformedResponseCode,
                message: "decoding InitialSnapshot from /api/v1/register: \(error)")
        }
    }

    /// GET /events — the long poll. `timeoutSeconds` should exceed the
    /// server's `event_queue_longpoll_timeout_seconds`.
    public func getEvents(
        queueId: String,
        lastEventId: Int,
        dontBlock: Bool = false,
        timeoutSeconds: Double = 100
    ) async throws -> [Event] {
        var params = [
            Param("queue_id", queueId),
            Param("last_event_id", String(lastEventId)),
        ]
        if dontBlock {
            params.append(Param("dont_block", "true"))
        }
        let result: GetEventsResult = try await request(
            ApiRequest(method: .get, path: "/api/v1/events", params: params, timeout: timeoutSeconds))
        return result.events
    }

    /// DELETE /events — clean up the queue on sign-out.
    public func deleteEventQueue(queueId: String) async throws {
        _ = try await send(
            ApiRequest(method: .delete, path: "/api/v1/events", params: [Param("queue_id", queueId)]))
    }
}
