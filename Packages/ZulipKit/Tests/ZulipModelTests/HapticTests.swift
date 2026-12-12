import Foundation
import Testing
import ZulipAPI
import ZulipTestSupport
@testable import ZulipModel

/// What earns a tap: a message the user sent, once, when the server takes
/// it or refuses it; a reaction or a star, each time the user toggles one.
struct HapticTallyTests {
    private let start = ContinuousClock.now
    /// Well past the burst limit, so a test of one rule isn't held up by
    /// the other.
    private let apart = HapticTally.burstInterval + .milliseconds(100)

    @Test func acceptedSendCountsOnceForItsAnswerAndItsEcho() {
        var tally = HapticTally()
        tally.sendBegan("a")
        tally.sendAccepted("a", at: start)
        tally.sendAccepted("a", at: start + apart)
        #expect(tally.sendsAccepted == 1)
        #expect(tally.sendsRefused == 0)
    }

    @Test func sendTheUserDidNotMakeHereCountsNothing() {
        var tally = HapticTally()
        // Restored from an earlier launch and sent by the outbox, or
        // refused by the server then.
        tally.sendAccepted("restored", at: start)
        tally.sendRefused("stale", at: start)
        #expect(tally.sendsAccepted == 0)
        #expect(tally.sendsRefused == 0)
    }

    @Test func refusedSendCountsAndEachRetryCountsItsOwnOutcome() {
        var tally = HapticTally()
        tally.sendBegan("a")
        tally.sendRefused("a", at: start)
        #expect(tally.sendsRefused == 1)

        tally.sendBegan("a")
        tally.sendRefused("a", at: start + apart)
        #expect(tally.sendsRefused == 2)

        tally.sendBegan("a")
        tally.sendAccepted("a", at: start + apart * 2)
        #expect(tally.sendsAccepted == 1)
        #expect(tally.sendsRefused == 2)
    }

    @Test func discardedSendCountsNothing() {
        var tally = HapticTally()
        tally.sendBegan("a")
        tally.sendDiscarded("a")
        // Its request was still in flight.
        tally.sendAccepted("a", at: start)
        #expect(tally.sendsAccepted == 0)
    }

    @Test func outboxSentTogetherCountsOnce() {
        var tally = HapticTally()
        for localId in ["a", "b", "c", "d", "e"] { tally.sendBegan(localId) }
        // The network returns: three go out one after another.
        tally.sendAccepted("a", at: start)
        tally.sendAccepted("b", at: start + .milliseconds(300))
        tally.sendAccepted("c", at: start + .milliseconds(600))
        #expect(tally.sendsAccepted == 1)
        // A refusal among them is another kind of outcome.
        tally.sendRefused("d", at: start + .milliseconds(700))
        #expect(tally.sendsRefused == 1)

        tally.sendAccepted("e", at: start + apart)
        #expect(tally.sendsAccepted == 2)
    }

    @Test func everyToggleCounts() {
        var tally = HapticTally()
        tally.toggled()
        tally.toggled()
        #expect(tally.toggles == 2)
        #expect(tally.sendsAccepted == 0)
    }
}

/// The store counts those where each action completes, and nowhere else:
/// not for what other people do, nor for what the user did on another
/// device.
@MainActor
struct ActionHapticTests {
    private func makeStore(
        transport: any ApiTransport, offline: OfflineStore? = nil, queueId: String = "q1"
    ) throws -> PerAccountStore {
        let account = Account(
            realmURL: URL(string: "https://test.example")!, email: "self@example.com", userId: 1)
        let snapshot = try ZulipJSON.decoder.decode(
            InitialSnapshot.self, from: Data(Fixtures.registerJSON(queueId: queueId).utf8))
        let connection = ApiConnection(
            realmURL: account.realmURL, email: account.email, apiKey: "key", transport: transport)
        return PerAccountStore(
            account: account, connection: connection, snapshot: snapshot, offline: offline)
    }

    /// The server's echo of a send from this device.
    private func echoJSON(localId: String, messageId: Int) -> String {
        """
        {"id": 9, "type": "message", "local_message_id": "\(localId)",
         "message": \(Fixtures.channelMessageJSON(id: messageId, senderId: 1, senderName: "Self")),
         "flags": ["read"]}
        """
    }

    @Test func acceptedSendTapsOnceForAnswerAndEcho() async throws {
        let store = try makeStore(transport: FakeTransport(
            script: [.json(#"{"result": "success", "id": 500}"#)], defaultResponse: .hang))
        store.send("hello there", to: .topic(streamId: 10, topic: "greetings"))
        #expect(store.haptics.sendsAccepted == 0)
        try await eventually("accepted") { store.haptics.sendsAccepted == 1 }

        let localId = try #require(store.outbox.first?.id)
        try store.handleEvent(decodeEvent(echoJSON(localId: localId, messageId: 500)))
        #expect(store.outbox.isEmpty)
        #expect(store.haptics.sendsAccepted == 1)
        #expect(store.haptics.sendsRefused == 0)
    }

    @Test func echoAheadOfTheAnswerTapsOnce() async throws {
        let transport = GatedTransport()
        let store = try makeStore(transport: transport)
        store.send("hello there", to: .topic(streamId: 10, topic: "greetings"))
        try await eventually("send out") { transport.parkedCount == 1 }

        let localId = try #require(store.outbox.first?.id)
        try store.handleEvent(decodeEvent(echoJSON(localId: localId, messageId: 500)))
        #expect(store.haptics.sendsAccepted == 1)

        transport.answerNext(.json(#"{"result": "success", "id": 500}"#))
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.haptics.sendsAccepted == 1)
    }

    @Test func refusedSendTapsAnErrorAndItsRetryTapsSuccess() async throws {
        let store = try makeStore(transport: FakeTransport(
            script: [
                .json(Fixtures.errorJSON(code: "BAD_REQUEST", msg: "nope"), status: 400),
                .json(#"{"result": "success", "id": 501}"#),
            ],
            defaultResponse: .hang))
        store.send("hello", to: .dm(userIds: [2]))
        try await eventually("refused") { store.haptics.sendsRefused == 1 }
        #expect(store.haptics.sendsAccepted == 0)

        store.retrySend(try #require(store.outbox.first?.id))
        try await eventually("accepted on the retry") { store.haptics.sendsAccepted == 1 }
        #expect(store.haptics.sendsRefused == 1)
    }

    @Test func sendHeldForTheNetworkTapsWhenItGoes() async throws {
        let store = try makeStore(transport: FakeTransport(
            script: [.timeout, .json(#"{"result": "success", "id": 502}"#)],
            defaultResponse: .hang))
        store.send("hello", to: .dm(userIds: [2]))
        try await eventually("queued") { store.outbox.first?.state == .queued }
        // Waiting for the network is neither outcome.
        #expect(store.haptics.sendsAccepted == 0)
        #expect(store.haptics.sendsRefused == 0)

        store.flushPending()
        try await eventually("accepted on the resend") { store.haptics.sendsAccepted == 1 }
        #expect(store.haptics.sendsRefused == 0)
    }

    @Test func outboxFromAnEarlierLaunchSendsWithoutATap() async throws {
        let offline = OfflineStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("zephyr-haptic-tests-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: offline.directory) }
        offline.saveOutbox([OutboxMessage(
            id: "queued-local", destination: .dm(userIds: [2]), content: "queued one",
            timestamp: 1750000000, state: .queued)])
        let store = try makeStore(
            transport: FakeTransport(
                script: [.json(#"{"result": "success", "id": 900}"#)], defaultResponse: .hang),
            offline: offline)

        store.flushPending()
        try await eventually("accepted") { store.deliveredSends["queued-local"] == 900 }
        try store.handleEvent(decodeEvent(echoJSON(localId: "queued-local", messageId: 900)))
        #expect(store.outbox.isEmpty)
        #expect(store.haptics.sendsAccepted == 0)
    }

    @Test func reactionAndStarTogglesTap() throws {
        let store = try makeStore(transport: FakeTransport(defaultResponse: .hang))
        try store.handleEvent(decodeEvent(Fixtures.messageEventJSON(
            eventId: 1, message: Fixtures.channelMessageJSON(id: 100))))

        let plain = try #require(store.messages[100])
        store.toggleReaction(
            message: plain, emojiName: "+1", emojiCode: "1f44d", reactionType: "unicode_emoji")
        #expect(store.haptics.toggles == 1)
        let reacted = try #require(store.messages[100])
        #expect(reacted.reactions.count == 1)
        store.toggleReaction(
            message: reacted, emojiName: "+1", emojiCode: "1f44d", reactionType: "unicode_emoji")
        #expect(store.haptics.toggles == 2)

        store.setStarred(true, messageId: 100)
        store.setStarred(false, messageId: 100)
        #expect(store.haptics.toggles == 4)
        #expect(store.haptics.sendsAccepted == 0)
    }

    @Test func whatHappensElsewhereTapsNothing() throws {
        let store = try makeStore(transport: FakeTransport(defaultResponse: .hang))
        // Someone else's message, and one of the user's own from another
        // device: it carries no local id.
        try store.handleEvent(decodeEvent(Fixtures.messageEventJSON(
            eventId: 1, message: Fixtures.channelMessageJSON(id: 100))))
        try store.handleEvent(decodeEvent(Fixtures.messageEventJSON(
            eventId: 2,
            message: Fixtures.channelMessageJSON(id: 101, senderId: 1, senderName: "Self"),
            flags: ["read"])))
        // The user's own reaction and star, made on another device.
        try store.handleEvent(decodeEvent(
            #"{"id": 3, "type": "reaction", "op": "add", "message_id": 100, "user_id": 1, "emoji_name": "octopus", "emoji_code": "1f419", "reaction_type": "unicode_emoji"}"#))
        try store.handleEvent(decodeEvent(Fixtures.flagsEventJSON(
            eventId: 4, op: "add", flag: "starred", messages: [100])))
        #expect(store.messages[100]?.reactions.count == 1)
        #expect(store.starredMessageIds == [100])

        #expect(store.haptics.sendsAccepted == 0)
        #expect(store.haptics.sendsRefused == 0)
        #expect(store.haptics.toggles == 0)
    }

    @Test func handoverCarriesTheTallyAndInFlightSends() async throws {
        let transport = GatedTransport()
        let old = try makeStore(transport: transport)
        old.setStarred(true, messageId: 100)
        try await eventually("star out") { transport.parkedCount == 1 }
        transport.answerNext(.json(#"{"result": "success", "msg": ""}"#))
        old.send("in flight", to: .dm(userIds: [2]))
        try await eventually("send out") { transport.parkedCount == 1 }

        // The rebuild's replacement starts where the old store was: the
        // swap itself is no tap.
        let new = try makeStore(transport: transport, queueId: "q2")
        new.adoptPendingWork(from: old)
        #expect(new.haptics.toggles == 1)
        #expect(new.haptics.sendsAccepted == 0)

        // The old send lands, and taps in the store on screen.
        transport.answerNext(.json(#"{"result": "success", "id": 900}"#))
        try await eventually("accepted in the successor") { new.haptics.sendsAccepted == 1 }
    }
}
