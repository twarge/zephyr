import Foundation
import Testing
import ZulipAPI
import ZulipDemo
@testable import ZulipModel

/// The demo organization behind the app's screenshot mode loads through the
/// real store, the same on every run.
@MainActor
struct DemoRealmTests {
    private func makeStore() async throws -> (GlobalStore, PerAccountStore) {
        let accounts = InMemoryAccountsStore()
        try accounts.save([Account(
            id: DemoRealm.accountId, realmURL: DemoRealm.realmURL, email: DemoRealm.selfEmail,
            userId: DemoRealm.selfUserId, realmName: DemoRealm.realmName)])
        let credentials = InMemoryCredentialStore()
        try credentials.setAPIKey("demo", realmURL: DemoRealm.realmURL, email: DemoRealm.selfEmail)
        let global = try GlobalStore(
            accountsStore: accounts, credentials: credentials, transport: DemoRealm.transport(),
            enablePresencePings: false, persistsToDisk: false, sleep: { _ in })
        let store = try await global.perAccountStore(for: DemoRealm.accountId)
        return (global, store)
    }

    @Test func registersWithPeopleChannelsAndUnreads() async throws {
        let (global, store) = try await makeStore()
        #expect(store.realmName == "Skylark Weather")
        #expect(store.users.count == 14)
        #expect(store.subscriptions.count == 11)
        #expect(store.channelFolders.map(\.name) == ["Community", "Projects", "Help & feedback"])
        #expect(store.unreads.totalCount == 51)
        #expect(store.starredMessageIds.count == 2)
        await global.shutdown(deleteQueues: false)
    }

    @Test func servesNarrowsAndSearch() async throws {
        let (global, store) = try await makeStore()
        let newest = try await store.connection.getMessages(anchor: .newest, numBefore: 100, numAfter: 0)
        #expect(newest.foundNewest == true)
        #expect(newest.messages.count == 50)
        #expect(newest.messages.allSatisfy { ($0.flags ?? []).contains("read") })

        let topic = DemoRealm.featuredTopic
        let transcript = try await store.connection.getMessages(
            anchor: .firstUnread, numBefore: 50, numAfter: 50,
            narrow: Narrow.topic(streamId: topic.channel, topic: topic.topic).apiElements)
        #expect(transcript.messages.count == 9)

        let search = try await store.connection.getMessages(
            anchor: .newest, numBefore: 50, numAfter: 0,
            narrow: [NarrowElement("search", .string(DemoRealm.searchTerm))])
        #expect(search.messages.count >= 8)
        #expect(search.messages.allSatisfy {
            ($0.matchContent ?? "").contains("highlight") || ($0.matchSubject ?? "").contains("highlight")
        })

        // An unread count's id, beyond what's served: the newest messages.
        let resumed = try await store.connection.getMessages(
            anchor: .id(9001), numBefore: 20, numAfter: 20)
        #expect(resumed.messages.last?.id == newest.messages.last?.id)

        let topics = try await store.connection.getTopics(streamId: topic.channel)
        #expect(topics.map(\.name).contains(topic.topic))
        let channels = try await store.connection.getAllStreams(includeArchived: true)
        #expect(channels.count == 23)
        #expect(channels.filter { $0.isArchived == true }.count == 2)
        await global.shutdown(deleteQueues: false)
    }

    @Test func picturesAreBundled() {
        for id in 1...14 {
            #expect(DemoRealm.avatarPNG(userId: id) != nil, "avatar \(id)")
        }
        #expect(DemoRealm.realmIconPNG != nil)
    }
}
