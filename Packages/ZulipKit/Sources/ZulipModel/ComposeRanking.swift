import Foundation
import ZulipAPI

/// Relevance ranking for compose autocomplete, mirroring the web app:
/// match quality buckets first (exact > prefix > word-start > substring),
/// then activity — who spoke in the open conversation, whom you've
/// DM'd, which channel last saw a message — then name.
///
/// Population sizes reach 60k users on the big realms, so ranking never
/// sorts the whole population: candidates stream through a top-k
/// selection.
public enum ComposeRanking {
    /// How well a query hits a name; lower ranks first.
    public enum MatchQuality: Int, Comparable, Sendable {
        case exact = 0
        case prefix
        /// Starts a later word ("Ab" in "Tim Abbott").
        case wordStart
        case substring

        public static func < (a: MatchQuality, b: MatchQuality) -> Bool {
            a.rawValue < b.rawValue
        }
    }

    /// The best quality across occurrences of `query` in `name`, nil when
    /// it never occurs. An empty query matches everything equally.
    public static func quality(of name: String, query: String) -> MatchQuality? {
        guard !query.isEmpty else { return .substring }
        var best: MatchQuality?
        var searchStart = name.startIndex
        while let range = name.range(
            of: query, options: .caseInsensitive,
            range: searchStart..<name.endIndex, locale: .current) {
            let quality: MatchQuality
            if range.lowerBound == name.startIndex {
                quality = range.upperBound == name.endIndex ? .exact : .prefix
            } else if name[name.index(before: range.lowerBound)].isWhitespace {
                quality = .wordStart
            } else {
                quality = .substring
            }
            best = min(best ?? quality, quality)
            // Prefix/exact only occur at the start; no later hit beats this.
            if best! <= .prefix { break }
            searchStart = name.index(after: range.lowerBound)
        }
        return best
    }

    /// Users matching `query`, most relevant first: match quality, who
    /// sent in the open conversation most recently, then DM recency,
    /// humans before bots, then name. Recency maps are message ids
    /// (globally monotonic — the id IS the recency order).
    public static func topUsers(
        _ users: some Sequence<User>, matching query: String, limit: Int,
        conversationRecency: [Int: Int], dmRecency: [Int: Int]
    ) -> [User] {
        let candidates = users.lazy.compactMap { user -> (User, MatchQuality)? in
            guard let quality = quality(of: user.fullName, query: query) else { return nil }
            return (user, quality)
        }
        return top(limit, of: candidates) { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            let aSpoke = conversationRecency[a.0.userId] ?? 0
            let bSpoke = conversationRecency[b.0.userId] ?? 0
            if aSpoke != bSpoke { return aSpoke > bSpoke }
            let aDm = dmRecency[a.0.userId] ?? 0
            let bDm = dmRecency[b.0.userId] ?? 0
            if aDm != bDm { return aDm > bDm }
            if a.0.isBot != b.0.isBot { return b.0.isBot }
            return a.0.fullName < b.0.fullName
        }.map(\.0)
    }

    /// One row of the @-mention typeahead.
    public enum MentionCandidate: Sendable, Hashable {
        case user(User)
        case group(UserGroup)
        case wildcard(WildcardMention)
    }

    /// What "@query" offers, most relevant first: people, user groups and
    /// wildcards share one list, ranked by match quality — a wildcard
    /// leads its bucket (typing "@all" means @all), then people in
    /// `topUsers` order, then groups by name. An empty query lists
    /// people, with the first wildcard after them. A query starting with
    /// "_" asks for a silent mention, as on the web: people and groups
    /// only (a silent wildcard is typed out by hand).
    public static func topMentions(
        users: some Sequence<User>, groups: some Sequence<UserGroup>,
        wildcards: [WildcardMention], matching rawQuery: String, limit: Int,
        conversationRecency: [Int: Int], dmRecency: [Int: Int]
    ) -> (candidates: [MentionCandidate], silent: Bool) {
        let silent = rawQuery.hasPrefix("_")
        let query = silent ? String(rawQuery.dropFirst()) : rawQuery
        let people = topUsers(
            users, matching: query, limit: limit,
            conversationRecency: conversationRecency, dmRecency: dmRecency)
        guard !query.isEmpty else {
            // People first; one wildcard keeps the feature discoverable.
            let wildcard = silent ? [] : wildcards.prefix(1).map(MentionCandidate.wildcard)
            return (people.prefix(limit - wildcard.count).map(MentionCandidate.user) + wildcard,
                    silent)
        }
        var ranked: [(MentionCandidate, MatchQuality, Int)] = []
        if !silent {
            // Wildcards complete from their first letters only: "al"
            // offers @all, "ll" doesn't.
            for wildcard in wildcards {
                if let quality = quality(of: wildcard.rawValue, query: query), quality <= .prefix {
                    ranked.append((.wildcard(wildcard), quality, 0))
                }
            }
        }
        for user in people {
            ranked.append((.user(user), quality(of: user.fullName, query: query) ?? .substring, 1))
        }
        let matchingGroups = groups.lazy.compactMap { group -> (UserGroup, MatchQuality)? in
            quality(of: group.name, query: query).map { (group, $0) }
        }
        for (group, quality) in top(limit, of: matchingGroups, by: { a, b in
            a.1 != b.1 ? a.1 < b.1 : a.0.name < b.0.name
        }) {
            ranked.append((.group(group), quality, 2))
        }
        // Stable within a kind: `ranked` holds each kind in its own order.
        let ordered = ranked.enumerated().sorted { a, b in
            if a.element.1 != b.element.1 { return a.element.1 < b.element.1 }
            if a.element.2 != b.element.2 { return a.element.2 < b.element.2 }
            return a.offset < b.offset
        }
        return (ordered.prefix(limit).map(\.element.0), silent)
    }

    /// Channels matching `query`, most relevant first: match quality, the
    /// channel being composed to, latest local message, the server's
    /// weekly traffic (covers channels we've never loaded), then name.
    public static func topChannels(
        _ subscriptions: some Sequence<Subscription>, matching query: String,
        limit: Int, currentStreamId: Int?, recency: [Int: Int]
    ) -> [Subscription] {
        let candidates = subscriptions.lazy.compactMap { sub -> (Subscription, MatchQuality)? in
            guard let quality = quality(of: sub.name, query: query) else { return nil }
            return (sub, quality)
        }
        return top(limit, of: candidates) { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if (a.0.streamId == currentStreamId) != (b.0.streamId == currentStreamId) {
                return a.0.streamId == currentStreamId
            }
            let aRecent = recency[a.0.streamId] ?? 0
            let bRecent = recency[b.0.streamId] ?? 0
            if aRecent != bRecent { return aRecent > bRecent }
            let aTraffic = a.0.streamWeeklyTraffic ?? -1
            let bTraffic = b.0.streamWeeklyTraffic ?? -1
            if aTraffic != bTraffic { return aTraffic > bTraffic }
            return a.0.name < b.0.name
        }.map(\.0)
    }

    /// Topics across channels whose name matches `query`, most relevant
    /// first: match quality on the displayed name (a resolved topic's ✔
    /// doesn't count), the channel being composed to, then recency. The
    /// empty topic ("general chat") has no name to match.
    public static func topTopics(
        _ lists: [Int: [ChannelTopic]], matching query: String, limit: Int,
        currentStreamId: Int?
    ) -> [(streamId: Int, topic: ChannelTopic)] {
        let candidates = lists.lazy.flatMap { streamId, topics in
            topics.lazy.compactMap { topic -> (Int, ChannelTopic, MatchQuality)? in
                let name = TopicName.displayName(topic.name)
                guard !name.isEmpty, let quality = quality(of: name, query: query)
                else { return nil }
                return (streamId, topic, quality)
            }
        }
        return top(limit, of: candidates) { a, b in
            if a.2 != b.2 { return a.2 < b.2 }
            if (a.0 == currentStreamId) != (b.0 == currentStreamId) {
                return a.0 == currentStreamId
            }
            // Message ids are unique, so this settles every tie.
            return a.1.maxId > b.1.maxId
        }.map { (streamId: $0.0, topic: $0.1) }
    }

    /// The k best elements in ranking order — O(n·log k), no full sort.
    /// Stable: among equals, earlier elements rank first.
    static func top<T>(
        _ k: Int, of elements: some Sequence<T>, by precedes: (T, T) -> Bool
    ) -> [T] {
        guard k > 0 else { return [] }
        var best: [T] = []
        best.reserveCapacity(k + 1)
        for element in elements {
            // Most elements lose to the current worst outright.
            if best.count >= k, !precedes(element, best[best.count - 1]) { continue }
            var low = 0
            var high = best.count
            while low < high {
                let mid = (low + high) / 2
                if precedes(element, best[mid]) { high = mid } else { low = mid + 1 }
            }
            best.insert(element, at: low)
            if best.count > k { best.removeLast() }
        }
        return best
    }
}
