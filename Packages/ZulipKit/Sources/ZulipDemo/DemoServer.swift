import Foundation
import ZulipAPI
import ZulipTestSupport

/// Answers the app's API requests from `DemoContent`, as a Zulip server
/// would: the register snapshot, message history for any narrow (search
/// included), topic lists and the channel directory. The event queue
/// never delivers anything, so nothing changes once the app has loaded.
struct DemoServer: @unchecked Sendable {
    let now: Date
    let timeZone: TimeZone

    /// Every message, oldest first, as the API returns them.
    private let messages: [[String: Any]]
    /// Message ids above every served message: the sidebar's unread
    /// counts (`DemoContent.unreadTopics`).
    private let unreadIds: [(channel: Int, topic: String, ids: [Int])]

    static let firstMessageId = 4001
    static let firstUnreadId = 9001
    static let featureLevel = 450

    init(now: Date, timeZone: TimeZone) {
        self.now = now
        self.timeZone = timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        func timestamp(_ message: DemoMessage) -> Int {
            let parts = message.time.split(separator: ":").compactMap { Int($0) }
            let day = calendar.date(byAdding: .day, value: -message.daysAgo, to: today) ?? today
            let date = calendar.date(
                bySettingHour: parts[0], minute: parts[1], second: 0, of: day) ?? day
            return Int(date.timeIntervalSince1970)
        }
        let ordered = DemoContent.messages
            .map { (timestamp($0), $0) }
            .sorted { $0.0 < $1.0 }
        messages = ordered.enumerated().map { index, entry in
            Self.messageObject(entry.1, id: Self.firstMessageId + index, timestamp: entry.0)
        }
        var next = Self.firstUnreadId
        unreadIds = DemoContent.unreadTopics.map { entry in
            defer { next += entry.count }
            return (entry.channel, entry.topic, Array(next..<(next + entry.count)))
        }
    }

    // MARK: Requests

    func respond(to request: RecordedRequest) -> FakeResponse? {
        let path = request.path
        switch (request.method, path) {
        case ("GET", "/api/v1/server_settings"):
            return .json(Fixtures.serverSettingsJSON(featureLevel: Self.featureLevel, version: "12.0"))
        case ("POST", "/api/v1/register"):
            return .json(registerJSON())
        case ("GET", "/api/v1/events"):
            // Nothing ever happens in the demo: the long poll never returns.
            return .hang
        case ("GET", "/api/v1/messages"):
            return .json(messagesJSON(request))
        case ("GET", "/api/v1/streams"):
            let includeArchived = request.queryValue("exclude_archived") == "false"
            let streams = DemoContent.channels
                .filter { includeArchived || !$0.archived }
                .map(Self.streamObject)
            return .json(Self.json(["result": "success", "msg": "", "streams": streams]))
        case ("GET", "/api/v1/reminders"):
            return .json(Self.json(["result": "success", "msg": "", "reminders": [Any]()]))
        case ("GET", _) where path.hasPrefix("/api/v1/users/me/") && path.hasSuffix("/topics"):
            let streamId = Int(path.split(separator: "/").dropLast().last ?? "") ?? 0
            return .json(topicsJSON(streamId: streamId))
        default:
            // Flags, presence, typing and the like: accepted, and nothing
            // comes of them.
            return .json(Self.json(["result": "success", "msg": ""]))
        }
    }

    // MARK: Register

    func registerJSON() -> String {
        let users = DemoContent.people.map { person -> [String: Any] in
            [
                "user_id": person.id, "email": person.email, "full_name": person.name,
                "is_bot": person.isBot, "is_active": true, "avatar_url": NSNull(),
                "role": person.id == 2 ? 200 : 400, "timezone": timeZone.identifier,
            ]
        }
        let subscribed = DemoContent.channels.filter { $0.subscribed && !$0.archived }
        let subscriptions = subscribed.map { channel -> [String: Any] in
            var object = Self.streamObject(channel)
            object["color"] = channel.color
            object["is_muted"] = false
            object["pin_to_top"] = false
            object["desktop_notifications"] = NSNull()
            return object
        }
        let unreadStreams = unreadIds.map { entry -> [String: Any] in
            ["stream_id": entry.channel, "topic": entry.topic, "unread_message_ids": entry.ids]
        }
        let unreadCount = unreadIds.reduce(0) { $0 + $1.ids.count }
        // DM conversations, newest message first.
        var dms: [String: Int] = [:]
        for message in messages where message["type"] as? String == "private" {
            let others = (message["display_recipient"] as? [[String: Any]] ?? [])
                .compactMap { $0["id"] as? Int }
                .filter { $0 != DemoContent.selfUserId }
                .sorted()
            let key = others.map(String.init).joined(separator: ",")
            dms[key] = max(dms[key] ?? 0, message["id"] as? Int ?? 0)
        }
        let recentDMs = dms
            .sorted { $0.value > $1.value }
            .map { key, maxId -> [String: Any] in
                ["max_message_id": maxId, "user_ids": key.split(separator: ",").compactMap { Int($0) }]
            }
        let starred = messages.filter { ($0["flags"] as? [String] ?? []).contains("starred") }
            .compactMap { $0["id"] as? Int }
        let object: [String: Any] = [
            "result": "success", "msg": "",
            "queue_id": "demo-queue", "last_event_id": -1,
            "zulip_version": "12.0", "zulip_feature_level": Self.featureLevel,
            "event_queue_longpoll_timeout_seconds": 90,
            "realm_name": DemoContent.realmName,
            "realm_icon_url": DemoRealm.realmIconPath,
            "realm_icon_source": "U",
            "realm_logo_url": "", "realm_logo_source": "D",
            "realm_night_logo_url": "", "realm_night_logo_source": "D",
            "max_message_length": 10000,
            "realm_users": users,
            "realm_non_active_users": [Any](),
            "cross_realm_bots": [Any](),
            "streams": DemoContent.channels.filter { !$0.archived }.map(Self.streamObject),
            "subscriptions": subscriptions,
            "channel_folders": DemoContent.folders.enumerated().map { index, folder -> [String: Any] in
                ["id": folder.id, "name": folder.name, "order": index, "is_archived": false,
                 "description": "", "rendered_description": ""]
            },
            "unread_msgs": [
                "count": unreadCount, "pms": [Any](), "streams": unreadStreams,
                "huddles": [Any](), "mentions": [Any](), "old_unreads_missing": false,
            ] as [String: Any],
            "starred_messages": starred,
            "recent_private_conversations": recentDMs,
            "user_topics": [Any](),
            "drafts": [Any](),
            "realm_emoji": [String: Any](),
            "user_settings": ["enter_sends": false, "wildcard_mentions_notify": true] as [String: Any],
            "is_admin": false,
            "realm_user_groups": [Any](),
        ]
        return Self.json(object)
    }

    // MARK: Messages

    private static func messageObject(_ message: DemoMessage, id: Int, timestamp: Int) -> [String: Any] {
        let sender = DemoContent.people.first { $0.id == message.sender }
        var flags = ["read"]
        if message.starred { flags.append("starred") }
        var object: [String: Any] = [
            "id": id, "sender_id": message.sender,
            "sender_full_name": sender?.name ?? "", "sender_email": sender?.email ?? "",
            "timestamp": timestamp, "content": message.html, "content_type": "text/html",
            "client": "website", "is_me_message": false, "avatar_url": NSNull(),
            "reactions": message.reactions.flatMap { reaction in
                reaction.users.map { user -> [String: Any] in
                    ["emoji_name": reaction.name, "emoji_code": reaction.code,
                     "reaction_type": "unicode_emoji", "user_id": user]
                }
            },
            "flags": flags, "submessages": [Any](),
        ]
        switch message.recipient {
        case .channel(let streamId, let topic):
            object["type"] = "stream"
            object["stream_id"] = streamId
            object["subject"] = topic
            object["display_recipient"] =
                DemoContent.channels.first { $0.id == streamId }?.name ?? ""
        case .dm(let others):
            object["type"] = "private"
            object["subject"] = ""
            let ids = Set(others + [message.sender]).sorted()
            object["display_recipient"] = ids.map { id -> [String: Any] in
                let person = DemoContent.people.first { $0.id == id }
                return ["id": id, "email": person?.email ?? "", "full_name": person?.name ?? "",
                        "is_mirror_dummy": false]
            }
        }
        return object
    }

    private struct Narrow {
        var streamId: Int?
        var topic: String?
        var dm: Set<Int>?
        var sender: Int?
        var search: [String] = []
        var starred = false
        var mentioned = false
        var dmsOnly = false
        var hasLink = false
        var unmatched = false
    }

    private func narrow(from request: RecordedRequest) -> Narrow {
        var narrow = Narrow()
        guard let text = request.queryValue("narrow"),
              let elements = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]]
        else { return narrow }
        for element in elements {
            let operand = element["operand"]
            switch element["operator"] as? String {
            case "channel", "stream":
                if let id = operand as? Int {
                    narrow.streamId = id
                } else if let name = operand as? String {
                    narrow.streamId = DemoContent.channels.first {
                        $0.name.caseInsensitiveCompare(name) == .orderedSame
                    }?.id ?? -1
                }
            case "topic":
                narrow.topic = operand as? String
            case "dm":
                if let ids = operand as? [Int] { narrow.dm = Set(ids) }
            case "sender":
                narrow.sender = operand as? Int
            case "search":
                narrow.search = (operand as? String ?? "")
                    .lowercased().split(separator: " ").map(String.init)
            case "is":
                switch operand as? String {
                case "starred": narrow.starred = true
                case "mentioned": narrow.mentioned = true
                case "dm", "private": narrow.dmsOnly = true
                case "unread": narrow.unmatched = true
                default: break
                }
            case "has":
                if operand as? String == "link" { narrow.hasLink = true } else { narrow.unmatched = true }
            default:
                break  // in:home, channels:public: every demo message.
            }
        }
        return narrow
    }

    private func matches(_ message: [String: Any], _ narrow: Narrow) -> Bool {
        if narrow.unmatched || narrow.mentioned { return false }
        let flags = message["flags"] as? [String] ?? []
        if narrow.starred, !flags.contains("starred") { return false }
        let isDM = message["type"] as? String == "private"
        if narrow.dmsOnly, !isDM { return false }
        if let streamId = narrow.streamId, message["stream_id"] as? Int != streamId { return false }
        if let topic = narrow.topic,
           (message["subject"] as? String)?.caseInsensitiveCompare(topic) != .orderedSame {
            return false
        }
        if let dm = narrow.dm {
            guard isDM else { return false }
            let ids = Set((message["display_recipient"] as? [[String: Any]] ?? [])
                .compactMap { $0["id"] as? Int })
            if ids != dm.union([DemoContent.selfUserId]) { return false }
        }
        if let sender = narrow.sender, message["sender_id"] as? Int != sender { return false }
        let content = message["content"] as? String ?? ""
        if narrow.hasLink, !content.contains("<a ") { return false }
        if !narrow.search.isEmpty {
            let text = (Self.plainText(content) + " " + (message["subject"] as? String ?? "")).lowercased()
            if !narrow.search.allSatisfy({ text.contains($0) }) { return false }
        }
        return true
    }

    func messagesJSON(_ request: RecordedRequest) -> String {
        let narrow = narrow(from: request)
        var matching = messages.filter { matches($0, narrow) }
        if !narrow.search.isEmpty {
            matching = matching.map { message in
                var message = message
                message["match_content"] = Self.highlight(message["content"] as? String ?? "", narrow.search)
                message["match_subject"] = Self.highlight(message["subject"] as? String ?? "", narrow.search)
                return message
            }
        }
        let ids = matching.compactMap { $0["id"] as? Int }
        let before = Int(request.queryValue("num_before") ?? "") ?? 0
        let after = Int(request.queryValue("num_after") ?? "") ?? 0
        let anchorValue = request.queryValue("anchor") ?? "newest"
        var anchorIndex: Int
        var resolvedAnchor: Int?
        switch anchorValue {
        case "oldest":
            anchorIndex = 0
        case "date":
            let date = request.queryValue("anchor_date").flatMap(Self.parseDate)
            let target = Int(date?.timeIntervalSince1970 ?? .infinity)
            anchorIndex = matching.firstIndex { ($0["timestamp"] as? Int ?? 0) >= target }
                ?? max(matching.count - 1, 0)
            resolvedAnchor = ids.indices.contains(anchorIndex) ? ids[anchorIndex] : nil
        case "newest", "first_unread":
            // Nothing served is unread: first_unread falls back to newest,
            // as a server does.
            anchorIndex = max(matching.count - 1, 0)
        default:
            let id = Int(anchorValue) ?? Int.max
            // The anchor message, or the newest one before it.
            anchorIndex = ids.lastIndex { $0 <= id } ?? -1
            if anchorIndex < 0 {
                // Everything is after the anchor.
                let window = Array(matching.prefix(after))
                return Fixtures.getMessagesJSON(
                    window.map(Self.json), foundNewest: window.count == matching.count,
                    foundOldest: true)
            }
            if ids[anchorIndex] != id {
                // Not served (an unread count beyond the history): the
                // newest messages before it, and nothing after.
                let window = Array(matching[max(0, anchorIndex - before + 1)...anchorIndex])
                return Fixtures.getMessagesJSON(
                    window.map(Self.json), foundNewest: anchorIndex == matching.count - 1,
                    foundOldest: anchorIndex - before + 1 <= 0)
            }
        }
        guard !matching.isEmpty else {
            return Fixtures.getMessagesJSON([], foundNewest: true, foundOldest: true)
        }
        let lower = max(0, anchorIndex - before)
        let upper = min(matching.count - 1, anchorIndex + after)
        let window = Array(matching[lower...upper])
        return Fixtures.getMessagesJSON(
            window.map(Self.json), foundNewest: upper == matching.count - 1,
            foundOldest: lower == 0, anchor: resolvedAnchor)
    }

    // MARK: Topics

    func topicsJSON(streamId: Int) -> String {
        var newest: [String: Int] = [:]
        for message in messages where message["stream_id"] as? Int == streamId {
            if let topic = message["subject"] as? String, let id = message["id"] as? Int {
                newest[topic] = max(newest[topic] ?? 0, id)
            }
        }
        for entry in unreadIds where entry.channel == streamId {
            newest[entry.topic] = max(newest[entry.topic] ?? 0, entry.ids.max() ?? 0)
        }
        let topics = newest
            .sorted { $0.value > $1.value }
            .map { ["name": $0.key, "max_id": $0.value] as [String: Any] }
        return Self.json(["result": "success", "msg": "", "topics": topics])
    }

    // MARK: Helpers

    private static func streamObject(_ channel: DemoChannel) -> [String: Any] {
        var object: [String: Any] = [
            "stream_id": channel.id, "name": channel.name, "description": channel.description,
            "rendered_description": "<p>\(channel.description)</p>",
            "invite_only": false, "is_web_public": false, "is_archived": channel.archived,
            "stream_weekly_traffic": channel.weeklyTraffic, "history_public_to_subscribers": true,
        ]
        object["folder_id"] = channel.folder.map { $0 } ?? NSNull()
        return object
    }

    /// The text of server HTML, without its tags.
    static func plainText(_ html: String) -> String {
        var text = ""
        var inTag = false
        for character in html {
            if character == "<" {
                inTag = true
            } else if character == ">" {
                inTag = false
            } else if !inTag {
                text.append(character)
            }
        }
        return text
    }

    /// Wraps each search term in the text (not the tags) in the server's
    /// highlight span.
    static func highlight(_ html: String, _ terms: [String]) -> String {
        var result = ""
        var text = ""
        func flush() {
            var remaining = Substring(text)
            while let range = terms.compactMap({ remaining.range(of: $0, options: .caseInsensitive) })
                .min(by: { $0.lowerBound < $1.lowerBound }) {
                result += remaining[..<range.lowerBound]
                result += "<span class=\"highlight\">\(remaining[range])</span>"
                remaining = remaining[range.upperBound...]
            }
            result += remaining
            text = ""
        }
        var inTag = false
        for character in html {
            if character == "<" {
                flush()
                inTag = true
                result.append(character)
            } else if inTag {
                result.append(character)
                if character == ">" { inTag = false }
            } else {
                text.append(character)
            }
        }
        flush()
        return result
    }

    private static func parseDate(_ text: String) -> Date? {
        ISO8601DateFormatter().date(from: text)
    }

    static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
