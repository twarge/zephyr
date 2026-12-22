import SwiftUI

/// Where the general preferences are, as the manual names it: a tab of
/// Settings on iOS; the Mac's Settings is one page.
#if os(macOS)
private let generalSettings = "Settings"
#else
private let generalSettings = "Settings → General"
#endif

/// The app manual: Help → Zephyr Help (⌘?) on macOS; the Help tab of
/// Settings on iOS (which has no system Help menu).
struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Zephyr Help")
                    .font(.title.weight(.semibold))

                helpSection("Servers and Accounts", bullets: [
                    "Add accounts in Settings → Accounts. Every signed-in server stays connected — notifications and unread badges cover all of them.",
                    "Each window shows one server. Use the server menu in the sidebar toolbar or press ⌘1–⌘9 to switch servers in the front window only. The numbers follow the order in Settings → Accounts.",
                    "Sign out of the current server from the sidebar's server menu.",
                ])

                helpSection("Windows and Navigation", bullets: [
                    "Open Quickly (⌘⇧O) jumps to any channel or view — start typing, or pick from the special views and your recent channels.",
                    "New Window (⌘⇧N) opens another window; double-clicking a sidebar item opens that conversation in its own window.",
                ] + Self.commandClickBullets + [
                    "In a topic, the window title is a menu: click it to reach the channel's full feed or its topic list.",
                    "In a channel's feed, the current topic pins to the top; click any topic header to focus that topic.",
                    "Right-click a topic in the sidebar or its header in the feed and choose View Links… to see links to and from that topic. Zephyr searches both your local archive and the server. Select a message link to jump to that message.",
                    "Narrow windows tuck the sidebar away automatically; widen the window to bring it back.",
                ])

                keyboardSection

                helpSection("Messages and Composing", bullets: [
                    "Hover a message for the react and star controls; right-click for Reply Quoting Message, Copy Message Reference, Move, Edit, and Delete — and, anywhere but the message's own topic, Go to Message in Topic (or in New Window).",
                    "Select an image and press Space for Quick Look; the arrow keys step through every image in the view.",
                    "Drag files anywhere into a conversation, or paste an image (⌘V), to upload — Send waits until uploads finish.",
                    "Press Return to send. To use Return for a new line on a connected keyboard, turn off Return sends messages in \(generalSettings). Then press ⌘Return to send. The on-screen Send key always sends.",
                    "With one server, Zephyr syncs this preference with your Zulip account's Enter sends setting. With several servers, Zephyr starts with the first server's setting.",
                    "Click the chevron beside the message field to open the resizable long-form editor. Click the eye to preview the rendered message. In this editor, Return starts a new line and ⇧Return sends.",
                    "When editing a message, press Return to save or ⇧Return to start a new line. If Return sends messages is off, press Return for a new line and ⌘Return to save. Return on the on-screen keyboard always starts a new line.",
                    "As you type, the topic field suggests existing topics in the channel. Enter a new name to start a topic.",
                    "Drafts save per conversation when you navigate away, and sync with the server.",
                ])

                helpSection("Offline and History", bullets: [
                    "Zephyr archives messages you've seen so you can scroll back and search offline. It queues outgoing messages and sends them when you reconnect.",
                    "\(generalSettings) controls how long the archive keeps history (starred messages are always kept). The server's history is never affected.",
                    "Zephyr keeps opened attachments for as long as it keeps message history. When the cache reaches the size limit set in \(generalSettings), Zephyr removes the least recently used files first.",
                    "On Mac, attachments open locked in Preview. Choose Duplicate to edit a copy.",
                ])
            }
            .padding(24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 460, idealHeight: 700)
        #endif
    }

    /// App-level shortcuts that live in menus rather than the in-view
    /// keymap.
    private static let appShortcuts: [(String, String)] = [
        ("⌘⇧O", "Open Quickly — channel or view"),
        ("⌘[  ⌘]", "Back / forward (in a compose list item: outdent / indent)"),
        ("⌥⌘0…6", "Go to Summary, Recent, Combined, Mentions, Starred, Drafts, Outbox"),
        ("⌘F", "Search"),
        ("⌘R", "Reply to the selected message"),
        ("⌥⌘R", "Reload the current view"),
        ("⌘⇧N", "New window"),
        ("⌘N", "New conversation"),
        ("⌘E", "Edit the selected message"),
        ("⌘⇧C", "Copy message reference"),
        ("⌘⇧K", "Mark conversation as read"),
        ("⌘B  ⌘I  ⌘K", "Bold / italic / link while composing"),
        ("⌘⇧X  ⌘⇧M  ⌘⇧9", "Strikethrough / code / quote"),
        ("⌘/  or  ?", "Show the shortcuts sheet"),
    ]

    private var keyboardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard Navigation")
                .font(.title3.weight(.semibold))
            Text(
                "Zephyr uses the Zulip web app's keymap. The single-key shortcuts work whenever no text field has focus — on the Mac, and on iPhone and iPad with a hardware keyboard.")
                .foregroundStyle(.secondary)
            ForEach(ShortcutsHelpView.sections, id: \.0) { title, rows in
                shortcutTable(title, rows: rows)
            }
            shortcutTable("App-wide", rows: Self.appShortcuts)
        }
    }

    private func shortcutTable(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.headline)
            ForEach(rows, id: \.1) { keys, action in
                HStack(alignment: .firstTextBaseline) {
                    Text(keys)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(width: 130, alignment: .leading)
                    Text(action)
                        .font(.callout)
                }
            }
        }
    }

    /// Window tabs (and the hover arrow's ⌘-click) are Mac-only.
    #if os(macOS)
    private static let commandClickBullets = [
        "⌘-click a message's Go to Message arrow to open its conversation in a new tab (or a new window — \(generalSettings)).",
    ]
    #else
    private static let commandClickBullets: [String] = []
    #endif

    private func helpSection(_ title: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
            ForEach(bullets, id: \.self) { bullet in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("•")
                        .foregroundStyle(.tertiary)
                    Text(bullet)
                }
                .font(.callout)
            }
        }
    }
}
