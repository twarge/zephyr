import SwiftUI
import ZulipModel

extension View {
    /// A tap for what the user just did in this account: success when the
    /// server takes a message they sent, an error when it refuses one, and
    /// a light tap for a reaction or a star toggled. Felt on iPhone; the
    /// system's haptic settings govern.
    func actionHaptics(store: PerAccountStore) -> some View {
        modifier(ActionHaptics(store: store))
    }
}

/// Its own modifier, so only it observes the store's tally (`HapticTally`
/// says what counts).
private struct ActionHaptics: ViewModifier {
    let store: PerAccountStore

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.success, trigger: store.haptics.sendsAccepted)
            .sensoryFeedback(.error, trigger: store.haptics.sendsRefused)
            .sensoryFeedback(.impact(weight: .light), trigger: store.haptics.toggles)
    }
}
