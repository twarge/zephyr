import Foundation

/// The haptics one account's actions have earned on this device, as
/// counts: a view plays a tap each time one goes up. Only what the user did
/// here is counted, as it lands. The rest of the store can't say that: a
/// star set on another device, a message sent from the web app and the
/// server's confirmation of a reaction all change the same state.
public struct HapticTally: Sendable {
    /// Sends the server accepted. A message counts once, by whichever
    /// comes first of its request's answer and its echo, and however many
    /// attempts it took: one held for the network counts when it goes.
    public private(set) var sendsAccepted = 0
    /// Sends the server refused, left in the outbox for a retry by hand.
    public private(set) var sendsRefused = 0
    /// Reactions added or removed, and stars set or cleared.
    public private(set) var toggles = 0

    /// Outcomes of one kind closer together than this count once: a
    /// reconnect that sends the whole outbox taps once, as it sounds once.
    static let burstInterval: Duration = .seconds(1)

    /// Sends the user made or retried that have no outcome yet. A message
    /// restored from an earlier launch is never here: the outbox sends it
    /// on its own, without a tap.
    private var awaiting: Set<String> = []
    private var lastAccepted: ContinuousClock.Instant?
    private var lastRefused: ContinuousClock.Instant?

    public init() {}

    /// The user sent a message, or retried one.
    mutating func sendBegan(_ localId: String) {
        awaiting.insert(localId)
    }

    /// The user discarded a message: a request still in flight for it
    /// takes no tap, whatever its answer.
    mutating func sendDiscarded(_ localId: String) {
        awaiting.remove(localId)
    }

    /// The server took the message: its request was answered, or its echo
    /// arrived.
    mutating func sendAccepted(_ localId: String, at now: ContinuousClock.Instant = .now) {
        guard awaiting.remove(localId) != nil else { return }
        if let lastAccepted, now - lastAccepted < Self.burstInterval { return }
        lastAccepted = now
        sendsAccepted += 1
    }

    /// The server refused the message. One the network failed is not
    /// refused: it waits in the outbox, still to be accepted.
    mutating func sendRefused(_ localId: String, at now: ContinuousClock.Instant = .now) {
        guard awaiting.remove(localId) != nil else { return }
        if let lastRefused, now - lastRefused < Self.burstInterval { return }
        lastRefused = now
        sendsRefused += 1
    }

    /// The user added or removed a reaction, or set or cleared a star.
    mutating func toggled() {
        toggles += 1
    }
}
