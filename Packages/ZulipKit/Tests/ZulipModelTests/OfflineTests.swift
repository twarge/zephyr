import Foundation
import Testing
import ZulipAPI
import ZulipTestSupport
@testable import ZulipModel

@MainActor
struct OfflineTests {
    private func tempOfflineStore() -> OfflineStore {
        OfflineStore(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("zephyr-offline-tests-\(UUID().uuidString)"))
    }

    private func makeStore(
        script: [FakeResponse], offline: OfflineStore? = nil,
        unreadMsgs: String = Fixtures.emptyUnreadsJSON, userSettings: String? = nil,
        cachedSnapshot: Bool = false
    ) throws -> (PerAccountStore, FakeTransport) {
        let transport = FakeTransport(script: script, defaultResponse: .hang)
        let account = Account(
            realmURL: URL(string: "https://test.example")!, email: "self@example.com", userId: 1)
        let snapshot = try ZulipJSON.decoder.decode(
            InitialSnapshot.self,
            from: Data(Fixtures.registerJSON(
                queueId: "q1", unreadMsgs: unreadMsgs, userSettings: userSettings).utf8))
        let connection = ApiConnection(
            realmURL: account.realmURL, email: account.email, apiKey: "key", transport: transport)
        return (
            PerAccountStore(
                account: account, connection: connection, snapshot: snapshot, offline: offline,
                cachedSnapshot: cachedSnapshot),
            transport)
    }

    private func fixtureMessage(
        id: Int, topic: String = "greetings",
        timestamp: Int = 1750000000, flags: [String]? = ["read"]
    ) throws -> Message {
        try ZulipJSON.decoder.decode(
            Message.self,
            from: Data(Fixtures.channelMessageJSON(
                id: id, topic: topic, timestamp: timestamp, flags: flags).utf8))
    }

    // MARK: Message database

    @Test func databaseRestoreIsBoundedPerConversation() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let db = try #require(offline.openDatabase())
        // 60 in one topic (over the per-conversation restore bound), 3 in
        // another; the database retains all of them.
        var all = try (1...60).map { try fixtureMessage(id: $0) }
        all += try (100...102).map { try fixtureMessage(id: $0, topic: "other") }
        try db.upsert(all, selfUserId: 1)
        #expect(try db.messageCount() == 63)

        let restored = try db.recentPerConversation(OfflineStore.messagesPerConversation)
        let byTopic = Dictionary(grouping: restored, by: \.subject)
        #expect(byTopic["greetings"]?.count == OfflineStore.messagesPerConversation)
        // The newest survive the bound.
        #expect(byTopic["greetings"]?.map(\.id).min() == 11)
        #expect(byTopic["other"]?.count == 3)
        #expect(restored.map(\.id) == restored.map(\.id).sorted())
    }

    @Test func databaseServesRecentTopics() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let db = try #require(offline.openDatabase())
        var all = try (1...3).map { try fixtureMessage(id: $0, topic: "alpha") }
        all += try (4...5).map { try fixtureMessage(id: $0, topic: "Beta") }
        // A case-variant merges into one topic, keeping the newest casing.
        all.append(try fixtureMessage(id: 6, topic: "beta"))
        try db.upsert(all, selfUserId: 1)

        #expect(try db.recentTopics(streamId: 10) == [
            ChannelTopic(name: "beta", maxId: 6),
            ChannelTopic(name: "alpha", maxId: 3),
        ])
        #expect(try db.recentTopics(streamId: 99).isEmpty)
    }

    @Test func databasePagesOlderHistory() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let db = try #require(offline.openDatabase())
        try db.upsert(try (1...60).map { try fixtureMessage(id: $0) }, selfUserId: 1)

        let page = try db.older(
            than: 31, matching: .topic(streamId: 10, topic: "Greetings"), limit: 20)
        #expect(page.map(\.id) == Array(11...30))
        #expect(try db.older(than: 31, matching: .channel(streamId: 99), limit: 20).isEmpty)
    }

    @Test func databaseFullTextSearch() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let db = try #require(offline.openDatabase())
        var special = try fixtureMessage(id: 7)
        special.content = "<p>the <b>flux capacitor</b> hums</p>"
        try db.upsert([special, try fixtureMessage(id: 8)], selfUserId: 1)

        #expect(try db.search("capacitor").map(\.id) == [7])
        #expect(try db.search("flux hums").map(\.id) == [7])
        // Topic and sender names are indexed too; HTML tags are not.
        #expect(try db.search("greetings").count == 2)
        #expect(try db.search("Other").count == 2)
        #expect(try db.search("nonexistent").isEmpty)
        #expect(try db.search("<p>").isEmpty)

        // Edits re-index; deletes drop out.
        special.content = "<p>quantum foam</p>"
        try db.upsert([special], selfUserId: 1)
        #expect(try db.search("capacitor").isEmpty)
        #expect(try db.search("quantum").map(\.id) == [7])
        #expect(try db.messageCount() == 2)
        try db.delete(ids: [7])
        #expect(try db.search("quantum").isEmpty)
        #expect(try db.messageCount() == 1)
    }

    @Test func pruneRemovesOldMessagesButKeepsStarred() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let db = try #require(offline.openDatabase())
        var ancient = try fixtureMessage(id: 1)
        ancient.timestamp = 1000
        var ancientStarred = try fixtureMessage(id: 2)
        ancientStarred.timestamp = 1000
        ancientStarred.flags = ["read", "starred"]
        let recent = try fixtureMessage(id: 3)
        try db.upsert([ancient, ancientStarred, recent], selfUserId: 1)

        let deleted = try db.prune(olderThan: Date(timeIntervalSince1970: 500_000))
        #expect(deleted == 1)
        #expect(try db.recentPerConversation(50).map(\.id) == [2, 3])
        // The pruned message leaves the search index too.
        #expect(try db.search("hello").map(\.id) == [2, 3])
    }

    @Test func retentionSettingPrunesThroughStore() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        var ancient = try fixtureMessage(id: 1)
        ancient.timestamp = 1000  // 1970: far outside any retention window.
        try #require(offline.openDatabase())
            .upsert([ancient, try fixtureMessage(id: 2)], selfUserId: 1)

        let (store, _) = try makeStore(script: [], offline: offline)
        store.messageRetentionDays = 5 * 365
        store.pruneMessageHistory()
        try await eventually("ancient row pruned") {
            guard let database = store.database else { return false }
            return (try? database.messageCount()) == 1
        }
    }

    @Test func legacyJSONCacheMigratesIntoDatabase() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let legacy = try (1...5).map { try fixtureMessage(id: $0) }
        try ZulipJSON.encoder.encode(legacy)
            .write(to: offline.directory.appendingPathComponent("messages.json"))

        let (store, _) = try makeStore(script: [], offline: offline)
        await store.restoreOfflineCache()
        #expect(store.messages.count == 5)
        #expect(try store.database?.messageCount() == 5)
        // The JSON file is consumed by the import.
        #expect(!FileManager.default.fileExists(
            atPath: offline.directory.appendingPathComponent("messages.json").path))
    }

    @Test func outboxAndActionsRoundTrip() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let outbox = [
            OutboxMessage(
                id: "a", destination: .topic(streamId: 10, topic: "greetings"),
                content: "hi", timestamp: 1, state: .queued),
            OutboxMessage(
                id: "b", destination: .dm(userIds: [2]),
                content: "yo", timestamp: 2, state: .sending),
        ]
        offline.saveOutbox(outbox)
        #expect(offline.loadOutbox() == outbox)

        let actions: [PendingAction] = [
            .updateFlags(messageIds: [1, 2], add: true, flag: "read"),
            .reaction(
                messageId: 3, add: true, emojiName: "octopus", emojiCode: "1f419",
                reactionType: "unicode_emoji"),
        ]
        offline.savePendingActions(actions)
        #expect(offline.loadPendingActions() == actions)
    }

    // MARK: Outbox offline behavior

    @Test func offlineSendQueuesAndFlushResends() async throws {
        let (store, transport) = try makeStore(script: [
            .networkError,
            .json(#"{"result": "success", "id": 500}"#),
        ])
        store.send("hello", to: .topic(streamId: 10, topic: "greetings"))
        try await eventually("send queued while offline") {
            store.outbox.first?.state == .queued
        }

        store.flushPending()
        try await eventually("flush resends") {
            transport.requests.count(where: { $0.path == "/api/v1/messages" }) == 2
        }
        // Still in the outbox awaiting its echo event.
        try await eventually("entry awaits echo") {
            store.outbox.first?.state == .sending
        }
    }

    @Test func serverRejectionStaysManual() async throws {
        let (store, _) = try makeStore(script: [
            .json(Fixtures.errorJSON(code: "BAD_REQUEST", msg: "nope"), status: 400)
        ])
        store.send("hello", to: .dm(userIds: [2]))
        try await eventually("marked failed, not queued") {
            if case .failed = store.outbox.first?.state { return true }
            return false
        }
    }

    @Test func outboxSurvivesRelaunch() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let (first, _) = try makeStore(script: [.networkError], offline: offline)
        first.send("stranded", to: .topic(streamId: 10, topic: "greetings"))
        try await eventually("queued") { first.outbox.first?.state == .queued }

        // Also persist an entry that was mid-send at "quit".
        offline.saveOutbox(
            first.outbox + [
                OutboxMessage(
                    id: "ambiguous", destination: .dm(userIds: [2]),
                    content: "did this go out?", timestamp: 1, state: .sending)
            ])

        let (second, _) = try makeStore(script: [], offline: offline)
        #expect(second.outbox.count == 2)
        #expect(second.outbox[0].state == .queued)
        // The mid-send entry restores as failed: resending might duplicate.
        if case .failed = second.outbox[1].state {
        } else {
            Issue.record("expected .failed, got \(second.outbox[1].state)")
        }
    }

    // MARK: Pending actions

    @Test func offlineReactionIsOptimisticAndReplays() async throws {
        let (store, transport) = try makeStore(script: [
            .networkError,
            .json(#"{"result": "success"}"#),
        ])
        store.handleEvent(
            try decodeEvent(
                Fixtures.messageEventJSON(
                    eventId: 1, message: Fixtures.channelMessageJSON(id: 100), flags: ["read"])))

        let message = try #require(store.messages[100])
        store.toggleReaction(
            message: message, emojiName: "octopus", emojiCode: "1f419",
            reactionType: "unicode_emoji")
        // Optimistic: visible immediately, even though the network is down.
        #expect(store.messages[100]?.reactions.contains {
            $0.userId == 1 && $0.emojiCode == "1f419"
        } == true)
        try await eventually("action recorded") { !store.pendingActions.isEmpty }

        store.flushPending()
        try await eventually("action replayed") { store.pendingActions.isEmpty }
        let replay = transport.requests.last
        #expect(replay?.path == "/api/v1/messages/100/reactions")
    }

    @Test func rejectedReplayIsDropped() async throws {
        let (store, _) = try makeStore(script: [
            .networkError,
            .json(Fixtures.errorJSON(code: "BAD_REQUEST", msg: "already reacted"), status: 400),
        ])
        store.setStarred(true, messageId: 42)
        try await eventually("action recorded") { !store.pendingActions.isEmpty }
        store.flushPending()
        try await eventually("rejected action dropped") { store.pendingActions.isEmpty }
    }

    @Test func markReadOfflineClearsLocallyAndQueues() async throws {
        let (store, _) = try makeStore(script: [.networkError])
        store.handleEvent(
            try decodeEvent(
                Fixtures.messageEventJSON(
                    eventId: 1, message: Fixtures.channelMessageJSON(id: 100), flags: [])))
        let key = ConversationKey.topic(streamId: 10, topic: "greetings")
        #expect(store.unreads.unreadIds[key]?.contains(100) == true)

        store.markConversationRead(key)
        #expect(store.unreads.unreadIds[key]?.contains(100) != true)
        try await eventually("mark-read queued") {
            store.pendingActions == [.updateFlags(messageIds: [100], add: true, flag: "read")]
        }
    }

    @Test func restoredActionsReapplyToSnapshotState() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        // Recorded last session, still unsynced: 100 read, 42 starred.
        offline.savePendingActions([
            .updateFlags(messageIds: [100], add: true, flag: "read"),
            .updateFlags(messageIds: [42], add: true, flag: "starred"),
        ])

        // The snapshot predates the queue (an offline relaunch, or a fresh
        // register before the replay lands): it still lists 100 as unread.
        let (store, _) = try makeStore(
            script: [], offline: offline,
            unreadMsgs: """
                {"count": 2, "pms": [], "streams": [
                  {"stream_id": 10, "topic": "greetings", "unread_message_ids": [100, 101]}],
                 "huddles": [], "mentions": [100], "old_unreads_missing": false}
                """)
        let key = ConversationKey.topic(streamId: 10, topic: "greetings")
        #expect(store.unreads.unreadIds[key] == [101])
        #expect(store.unreads.mentionIds.isEmpty)
        #expect(store.starredMessageIds.contains(42))
    }

    @Test func readPolicyEventSupersedesOnlyCachedRegistration() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        let settings = #"{"web_mark_read_on_scroll_policy":1}"#
        let (store, _) = try makeStore(script: [], offline: offline, userSettings: settings)
        try store.handleEvent(decodeEvent(
            #"{"id":1,"type":"user_settings","op":"update","property":"web_mark_read_on_scroll_policy","value":3}"#))
        let (warm, _) = try makeStore(
            script: [], offline: offline, userSettings: settings, cachedSnapshot: true)
        #expect(warm.markReadPolicy == .never)
        let (live, _) = try makeStore(script: [], offline: offline, userSettings: settings)
        #expect(live.markReadPolicy == .always)
    }

    @Test func searchReadChecksAndUpdatesTheSameFilter() async throws {
        let (store, transport) = try makeStore(script: [
            .json(Fixtures.getMessagesJSON([Fixtures.channelMessageJSON(id: 50)])),
            .json(#"{"result":"success","processed_count":1,"updated_count":1,"found_oldest":true,"found_newest":true}"#)
        ])
        let search = Narrow.custom([NarrowElement("search", .string("orchid"))])
        let found = try await store.hasServerUnreads(in: search)
        #expect(found)
        store.markFeedRead(search)
        try await eventually("search marked") { transport.requests.count == 2 }
        let probe = try #require(transport.requests[0].queryValue("narrow"))
        let update = try #require(transport.requests[1].formValue("narrow"))
        #expect(transport.requests[1].path == "/api/v1/messages/flags/narrow")
        for filter in [probe, update] {
            #expect(filter.contains("orchid"))
            #expect(filter.contains("unread"))
        }
        store.markFeedRead(.custom([]))
        #expect(transport.requests.count == 2)
    }

    @Test func offlineReadPolicyReplays() async throws {
        let (store, transport) = try makeStore(
            script: [.networkError, .json(#"{"result": "success"}"#)])
        store.setMarkReadPolicy(.never)
        #expect(store.markReadPolicy == .never)
        try await eventually("policy queued") {
            store.pendingActions == [.updateMarkReadPolicy(.never)]
        }
        store.flushPending()
        try await eventually("policy replayed") { store.pendingActions.isEmpty }
        #expect(transport.requests.last?.formValue("web_mark_read_on_scroll_policy") == "3")
    }

    @Test func offlineEnterSendsIsOptimisticAndReplays() async throws {
        let (store, transport) = try makeStore(
            script: [.networkError, .json(#"{"result": "success"}"#)],
            userSettings: #"{"enter_sends": true}"#)
        store.setEnterSends(false)
        #expect(store.serverEnterSends == false)
        try await eventually("change queued") {
            store.pendingActions == [.updateSettings(enterSends: false)]
        }

        store.flushPending()
        try await eventually("change replayed") { store.pendingActions.isEmpty }
        let replay = transport.requests.last
        #expect(replay?.path == "/api/v1/settings")
        #expect(replay?.formValue("enter_sends") == "false")
    }

    @Test func restoredSettingsChangeOverridesSnapshot() throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        offline.savePendingActions([.updateSettings(enterSends: false), .updateMarkReadPolicy(.never)])
        let (store, _) = try makeStore(
            script: [], offline: offline, userSettings: #"{"enter_sends": true}"#)
        #expect(store.serverEnterSends == false)
        #expect(store.markReadPolicy == .never)
    }

    @Test func restoredMarkUnreadRefilesAfterCacheRestore() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        try #require(offline.openDatabase())
            .upsert([try fixtureMessage(id: 100)], selfUserId: 1)
        offline.savePendingActions([
            .updateFlags(messageIds: [100], add: false, flag: "read")
        ])

        let (store, _) = try makeStore(script: [], offline: offline)
        // At init the message map is empty, so the refile can't locate 100;
        // the pass after cache hydration files it.
        #expect(store.unreads.totalCount == 0)
        await store.restoreOfflineCache()
        let key = ConversationKey.topic(streamId: 10, topic: "greetings")
        #expect(store.unreads.unreadIds[key] == [100])
    }

    @Test func backloggedActionsPreserveOrder() async throws {
        let (store, _) = try makeStore(script: [.networkError])
        store.setStarred(true, messageId: 1)
        try await eventually("first queued") { store.pendingActions.count == 1 }
        // With a backlog, later actions join the queue without racing ahead.
        store.setStarred(false, messageId: 1)
        #expect(store.pendingActions == [
            .updateFlags(messageIds: [1], add: true, flag: "starred"),
            .updateFlags(messageIds: [1], add: false, flag: "starred"),
        ])
    }

    // MARK: Rate limiting

    @Test func rateLimitedActionRequeuesAndReplays() async throws {
        let (store, transport) = try makeStore(script: [
            .json(Fixtures.rateLimitJSON(retryAfter: 0.05), status: 429),
            .json(#"{"result": "success"}"#),
        ])
        // The rate-limited attempt definitively didn't execute: it queues
        // (not dropped as a rejection) and replays after the retry-after.
        store.setStarred(true, messageId: 42)
        try await eventually("replayed after retry-after") {
            transport.requests.count == 2 && store.pendingActions.isEmpty
        }
        #expect(store.starredMessageIds.contains(42))
    }

    @Test func rateLimitedFlushKeepsBacklogAndRetries() async throws {
        let (store, transport) = try makeStore(script: [
            .networkError,
            .json(Fixtures.rateLimitJSON(retryAfter: 0.05), status: 429),
            .json(#"{"result": "success"}"#),
        ])
        store.setStarred(true, messageId: 42)
        try await eventually("queued offline") { store.pendingActions.count == 1 }

        store.flushPending()
        try await eventually("replayed after retry-after") {
            transport.requests.count == 3 && store.pendingActions.isEmpty
        }
    }

    @Test func rateLimitedSendRequeuesAndAutoResends() async throws {
        let (store, transport) = try makeStore(script: [
            .json(Fixtures.rateLimitJSON(retryAfter: 0.05), status: 429),
            .json(#"{"result": "success", "id": 500}"#),
        ])
        store.send("hello", to: .topic(streamId: 10, topic: "greetings"))
        try await eventually("resent after retry-after") {
            transport.requests.count(where: { $0.path == "/api/v1/messages" }) == 2
        }
        // Awaiting its echo, exactly like a reconnect resend.
        try await eventually("entry awaits echo") {
            store.outbox.first?.state == .sending
        }
    }

    // MARK: Cached transcripts

    @Test func cachedMessagesRenderOfflineAndRefetchOnReconnect() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        try #require(offline.openDatabase())
            .upsert(try (1...5).map { try fixtureMessage(id: $0) }, selfUserId: 1)

        let (store, _) = try makeStore(script: [.networkError], offline: offline)
        await store.restoreOfflineCache()
        #expect(store.messages.count == 5)
        // Cached history also seeds sidebar recency.
        #expect(store.conversations.conversations.contains {
            $0.key == .topic(streamId: 10, topic: "greetings")
        })

        let list = MessageListModel(store: store, narrow: .topic(streamId: 10, topic: "greetings"))
        await list.fetchInitial()
        #expect(list.isOfflineFallback)
        #expect(list.messages.map(\.id) == [1, 2, 3, 4, 5])
        #expect(list.fetchError != nil)
    }

    @Test func cachedTranscriptRendersBeforeFetchResolves() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        try #require(offline.openDatabase())
            .upsert(try (1...5).map { try fixtureMessage(id: $0) }, selfUserId: 1)

        // An empty script leaves the initial fetch hanging (the transport's
        // default), the way a slow network would: the cached transcript must
        // render without waiting for it.
        let (store, _) = try makeStore(script: [], offline: offline)
        await store.restoreOfflineCache()

        let list = MessageListModel(store: store, narrow: .topic(streamId: 10, topic: "greetings"))
        let fetch = Task { await list.fetchInitial() }
        defer { fetch.cancel() }
        try await eventually("cached render while the fetch is pending") {
            list.didInitialFetch && list.isOfflineFallback
                && list.messages.map(\.id) == [1, 2, 3, 4, 5]
        }
        #expect(list.fetchError == nil)
    }

    @Test func cachedWindowAnchorsAtFirstUnread() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        // Ids 1–2 read, 3–5 unread and recent (a stale backlog would open
        // at the newest instead, with no marker).
        let now = Int(Date.now.timeIntervalSince1970)
        var all = try (1...2).map { try fixtureMessage(id: $0, timestamp: now) }
        all += try (3...5).map { try fixtureMessage(id: $0, timestamp: now, flags: []) }
        try #require(offline.openDatabase()).upsert(all, selfUserId: 1)

        let (store, _) = try makeStore(script: [.networkError], offline: offline)
        await store.restoreOfflineCache()
        let list = MessageListModel(store: store, narrow: .topic(streamId: 10, topic: "greetings"))
        await list.fetchInitial()
        #expect(list.firstUnreadMarkerId == 3)
        #expect(list.messages.map(\.id) == [1, 2, 3, 4, 5])
    }

    @Test func cachedWindowStaleBacklogStillMarksRecentResumePoint() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        // Same resume rule as the fetch. The channel holds one never-read
        // ancient topic (id 1) plus two active ones: the ancient unread is
        // stale backlog, so the preview anchors at the oldest fresh unread
        // (the arrivals, 118+) instead.
        let now = Int(Date.now.timeIntervalSince1970)
        var all = [try fixtureMessage(id: 1, topic: "dead", flags: [])]
        all += try (2...61).map { try fixtureMessage(id: $0, topic: "b", timestamp: now) }
        all += try (62...117).map { try fixtureMessage(id: $0, topic: "c", timestamp: now) }
        all += try (118...121).map {
            try fixtureMessage(id: $0, topic: "c", timestamp: now, flags: [])
        }
        try #require(offline.openDatabase()).upsert(all, selfUserId: 1)

        // The launch restore keeps the newest 50 per conversation: id 1,
        // b's 12–61, c's 72–121 — all within the window around 118.
        let (store, _) = try makeStore(script: [.networkError], offline: offline)
        await store.restoreOfflineCache()
        let list = MessageListModel(store: store, narrow: .channel(streamId: 10))
        await list.fetchInitial()
        #expect(list.firstUnreadMarkerId == 118)
        #expect(list.messages.map(\.id) == [1] + Array(12...61) + Array(72...121))
        #expect(list.haveNewest)
    }

    @Test func databaseDatesTheResumeFloor() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        // Unread ids carry no dates. The database (not restored into
        // memory here) holds a months-old message at id 60, so unread 50
        // is stale backlog and the feed resumes at 500 in one request.
        let now = Int(Date.now.timeIntervalSince1970)
        let database = try #require(offline.openDatabase())
        try database.upsert(
            [try fixtureMessage(id: 60), try fixtureMessage(id: 490, timestamp: now - 86400)],
            selfUserId: 1)
        #expect(try database.newestId(sentBefore: .now.addingTimeInterval(-14 * 86400)) == 60)

        let (store, transport) = try makeStore(
            script: [
                .json(Fixtures.getMessagesJSON([
                    Fixtures.channelMessageJSON(id: 500, timestamp: now - 3600)
                ]))
            ],
            offline: offline,
            unreadMsgs: """
                {"count": 2, "pms": [], "streams": [
                  {"stream_id": 10, "topic": "greetings", "unread_message_ids": [50, 500]}],
                 "huddles": [], "mentions": [], "old_unreads_missing": false}
                """)
        let list = MessageListModel(store: store, narrow: .combinedFeed(includesMuted: true))
        await list.fetchInitial()
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].queryValue("anchor") == "500")
        #expect(list.firstUnreadMarkerId == 500)
    }

    @Test func listOpenedBeforeRestoreRendersWhenRestoreLands() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        // A starred narrow: the database can't filter it (flags live in
        // the payload), so only the restored in-memory map can serve it —
        // the cold-launch shape that used to stick at a spinner.
        var all = try (1...3).map { try fixtureMessage(id: $0) }
        all += try (4...5).map { try fixtureMessage(id: $0, flags: ["read", "starred"]) }
        try #require(offline.openDatabase()).upsert(all, selfUserId: 1)

        // An empty script leaves the fetch hanging, like a dead network.
        let (store, _) = try makeStore(script: [], offline: offline)
        let list = MessageListModel(store: store, narrow: .starred)
        let fetch = Task { await list.fetchInitial() }
        defer { fetch.cancel() }
        try await eventually("fetch is pending") { list.isFetching }
        #expect(!list.didInitialFetch)

        // The launch restore lands and hands the waiting list its cache.
        await store.restoreOfflineCache()
        try await eventually("starred render after restore") {
            list.didInitialFetch && list.messages.map(\.id) == [4, 5]
        }
    }

    @Test func brandImagesRoundTrip() {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        #expect(offline.loadBrandImage(key: "realm-icon") == nil)
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        offline.saveBrandImage(bytes, key: "realm-icon")
        #expect(offline.loadBrandImage(key: "realm-icon") == bytes)
    }

    @Test func uncoveredNarrowFallsBackToDatabase() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        try #require(offline.openDatabase())
            .upsert(try (1...5).map { try fixtureMessage(id: $0) }, selfUserId: 1)

        // No restore: the in-memory map is empty, as for a conversation
        // whose history never entered this session.
        let (store, _) = try makeStore(script: [.networkError], offline: offline)
        let list = MessageListModel(store: store, narrow: .topic(streamId: 10, topic: "greetings"))
        await list.fetchInitial()
        try await eventually("database-backed render") {
            list.isOfflineFallback && list.messages.map(\.id) == [1, 2, 3, 4, 5]
        }
        // Database copies are cache-marked: a later fetched copy replaces them.
        #expect(store.cachedMessageIds.contains(3))
    }

    @Test func offlineScrollbackPagesFromDatabase() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        try #require(offline.openDatabase())
            .upsert(try (1...60).map { try fixtureMessage(id: $0) }, selfUserId: 1)

        // Restore loads the newest 50 (ids 11–60); the rest live only on disk.
        let (store, _) = try makeStore(
            script: [.networkError, .networkError], offline: offline)
        await store.restoreOfflineCache()
        #expect(store.messages.count == 50)

        let list = MessageListModel(store: store, narrow: .topic(streamId: 10, topic: "greetings"))
        await list.fetchInitial()
        #expect(list.messages.first?.id == 11)

        // Scrolling up offline pages ids 1–10 out of the database.
        await list.fetchOlder()
        #expect(list.messages.first?.id == 1)
        #expect(list.messages.count == 60)
    }

    @Test func offlineSearchUsesFullTextIndex() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        var special = try fixtureMessage(id: 3)
        special.content = "<p>zephyr rising</p>"
        try #require(offline.openDatabase())
            .upsert([special, try fixtureMessage(id: 4)], selfUserId: 1)

        // The search asks personal history and public channels: both fail.
        let (store, _) = try makeStore(script: [.networkError, .networkError], offline: offline)
        let list = MessageListModel(
            store: store, narrow: .custom([NarrowElement("search", .string("zephyr"))]))
        await list.fetchInitial()
        try await eventually("offline search results") {
            list.messages.map(\.id) == [3] && list.isOfflineFallback
        }
    }

    @Test func fetchedCopyBeatsCachedCopy() async throws {
        let offline = tempOfflineStore()
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        try #require(offline.openDatabase())
            .upsert([try fixtureMessage(id: 1)], selfUserId: 1)

        let (store, _) = try makeStore(script: [], offline: offline)
        await store.restoreOfflineCache()
        var fresh = try fixtureMessage(id: 1)
        fresh.content = "<p>edited while we were away</p>"
        store.reconcileFetchedMessages([fresh])
        #expect(store.messages[1]?.content == "<p>edited while we were away</p>")

        // Once replaced, the ordinary rule returns: stored beats fetched.
        var stale = try fixtureMessage(id: 1)
        stale.content = "<p>stale</p>"
        store.reconcileFetchedMessages([stale])
        #expect(store.messages[1]?.content == "<p>edited while we were away</p>")
    }
}
