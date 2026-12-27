import SwiftUI
import UserNotifications
import ZulipAPI
import ZulipModel

/// System Settings states that silently defeat the preferences below:
/// a denied permission suppresses banners and the app icon badge alike,
/// and the badge has its own per-app toggle.
private enum SystemNotificationIssue {
    case denied
    case badgesOff

    var explanation: String {
        switch self {
        case .denied:
            "Notifications are turned off for Zephyr in System Settings, "
                + "so message banners and the app icon badge won't appear."
        case .badgesOff:
            "App icon badges are turned off for Zephyr in System Settings."
        }
    }
}

enum BadgePolicy: String, CaseIterable, Identifiable {
    case dmsAndMentions
    case allUnreads
    case none

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dmsAndMentions: "Direct messages and mentions"
        case .allUnreads: "All unread messages"
        case .none: "None"
        }
    }
}

enum DmSortOrder: String, CaseIterable, Identifiable {
    case lastMessage
    case activity

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lastMessage: "Most recent message"
        case .activity: "Recent activity"
        }
    }
}

struct SettingsView: View {
    #if os(macOS)
    /// The page's full height: the window is never taller than this.
    @State private var contentHeight = CGFloat.infinity
    private static let minHeight: CGFloat = 320
    #endif

    var body: some View {
        #if os(macOS)
        // One page — the servers, then every other preference — in a
        // scroll view, so the window can be whatever height suits the
        // screen and the captions wrap in full rather than truncating.
        let maxHeight = max(contentHeight, Self.minHeight)
        ScrollView {
            VStack(spacing: 0) {
                AccountsSettings()
                Divider()
                    .padding(.horizontal, 20)
                GeneralSettings()
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                contentHeight = height
            }
        }
        // Wide enough for the form's two columns: at 460 the longest
        // label and the longest toggle were cut off at the window's edges.
        .frame(width: 520)
        .frame(
            minHeight: Self.minHeight, idealHeight: min(680, maxHeight), maxHeight: maxHeight)
        // SwiftUI makes a Settings window fixed-size whatever its content
        // allows. The style bit is all that's missing: the limits above
        // then confine resizing to the height.
        .background(WindowReader { $0?.styleMask.insert(.resizable) })
        #else
        // A plain dismissable sheet — no fixed frame (that broke the
        // sheet geometry); each tab gets its own navigation stack and a
        // native grouped form. Help lives here (iOS has no Help menu).
        TabView {
            Tab("General", systemImage: "gearshape") {
                NavigationStack {
                    GeneralSettings()
                        .navigationTitle("General")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            Tab("Accounts", systemImage: "person.crop.circle") {
                NavigationStack {
                    AccountsSettings()
                        .navigationTitle("Accounts")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            Tab("Help", systemImage: "questionmark.circle") {
                NavigationStack {
                    HelpView()
                        .navigationTitle("Help")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        #endif
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("badgePolicy") private var badgePolicy = BadgePolicy.dmsAndMentions.rawValue
    @AppStorage("notificationsEnabled") private var notificationsEnabled = true
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = false
    @AppStorage(MessageSounds.personalKey) private var personalSound =
        MessageSounds.defaultPersonal
    @AppStorage(MessageSounds.otherKey) private var otherSound = MessageSounds.defaultOther
    @AppStorage(MessageSounds.sendKey) private var sendSound = true
    @AppStorage("messageRetentionYears") private var messageRetentionYears = 5
    @AppStorage(MediaFileCache.sizeLimitKey) private var mediaCacheLimitMB =
        MediaFileCache.defaultSizeLimitMB
    @AppStorage("dmSortOrder") private var dmSortOrder = DmSortOrder.lastMessage.rawValue
    @AppStorage("recentSearchLimit") private var recentSearchLimit = 5
    @AppStorage("channelsAboveDMs") private var channelsAboveDMs = true
    @AppStorage("topicsFollowSelection") private var topicsFollowSelection = true
    @AppStorage("combinedShowsMuted") private var combinedShowsMuted = false
    @AppStorage("serverNameInTitles") private var serverNameInTitles =
        serverNameInTitlesDefault
    @AppStorage(ComposeBar.returnSendsKey) private var returnSends = true
    #if os(macOS)
    /// Read at click time by DetachedWindowTabs (same key and default).
    @AppStorage("commandClickOpensTab") private var commandClickOpensTab = true
    #endif
    @State private var notificationIssue: SystemNotificationIssue?

    var body: some View {
        Group {
            #if os(macOS)
            macForm
            #else
            iosForm
            #endif
        }
        .task { await refreshNotificationIssue() }
        // Hear a sound as it's chosen.
        .onChange(of: personalSound) { MessageSounds.preview(personalSound) }
        .onChange(of: otherSound) { MessageSounds.preview(otherSound) }
        .onChange(of: badgePolicy) {
            UnreadMirror.shared.refresh()
            Task { await refreshNotificationIssue() }
        }
        // Re-check on return from System Settings.
        .onReceive(
            NotificationCenter.default.publisher(
                for: Platform.didBecomeActiveNotification)
        ) { _ in
            Task { await refreshNotificationIssue() }
        }
    }

    private func refreshNotificationIssue() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationIssue =
            switch settings.authorizationStatus {
            case .denied: .denied
            case .authorized, .provisional:
                settings.badgeSetting == .disabled
                    && (BadgePolicy(rawValue: badgePolicy) ?? .dmsAndMentions) != .none
                    ? .badgesOff : nil
            default: nil
            }
    }

    @ViewBuilder
    private var notificationIssueRows: some View {
        if let issue = notificationIssue {
            Label(issue.explanation, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                #if os(macOS)
                .frame(width: Self.captionWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                #endif
            #if os(macOS)
            Button("Open System Settings…") {
                Platform.openNotificationSettings()
            }
            .controlSize(.small)
            #else
            Button("Open Notification Settings") {
                Platform.openNotificationSettings()
            }
            #endif
        }
    }

    private func applyRetention() {
        model.global.messageRetentionDays =
            AppModel.retentionDays(forYears: messageRetentionYears)
        MediaFileCache.scheduleSweep()
    }

    @ViewBuilder
    private var soundOptions: some View {
        Text("None").tag(MessageSounds.none)
        #if os(macOS)
        Divider()
        #endif
        ForEach(MessageSounds.names, id: \.self) { name in
            Text(MessageSounds.label(name)).tag(name)
        }
    }

    private var soundsCaption: Text {
        Text("Other messages are new ones in the conversation or channel you're reading, and in channels you get notifications for. The sounds are Zulip's; Ding is by InspectorJ (CC BY 3.0).")
    }

    @ViewBuilder
    private var retentionOptions: some View {
        Text("1 year").tag(1)
        Text("2 years").tag(2)
        Text("5 years").tag(5)
        Text("10 years").tag(10)
        Text("Forever").tag(0)
    }

    @ViewBuilder
    private var cacheLimitOptions: some View {
        Text("100 MB").tag(100)
        Text("250 MB").tag(250)
        Text("500 MB").tag(500)
        Text("1 GB").tag(1000)
        Text("2 GB").tag(2000)
        Text("5 GB").tag(5000)
    }

    private var readSettings: some View {
        ForEach(model.global.accounts, id: \.id) { account in
            if account.isEnabled, let store = model.global.stores[account.id] {
                Picker("Automatically mark messages as read", selection: Binding(
                    get: { store.markReadPolicy }, set: { store.setMarkReadPolicy($0) }
                )) {
                    Text("Always").tag(MarkReadPolicy.always)
                    Text("Only in conversation views").tag(MarkReadPolicy.conversationsOnly)
                    Text("Never").tag(MarkReadPolicy.never)
                }
                Text("Shared with Zulip web and desktop · \(account.email) · \(account.realmURL.host() ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// With one server, the toggle is that server's Enter sends setting
    /// (written back to it); with several, the app's own preference.
    private var returnSendsBinding: Binding<Bool> {
        Binding(
            get: { model.returnSendsServer?.serverEnterSends ?? returnSends },
            set: { newValue in
                returnSends = newValue
                model.returnSendsServer?.setEnterSends(newValue)
            })
    }

    private var returnSendsCaption: Text {
        #if os(macOS)
        Text("In the message field. When off, Return starts a new line and ⌘Return sends. The long-form editor always sends with ⇧Return. With one server, this is your Zulip account's Enter sends setting; with several, it starts from the first one's.")
        #else
        Text("In the message field, with a connected keyboard. When off, Return starts a new line and ⌘Return sends; the on-screen keyboard's Send key always sends. The long-form editor always sends with ⇧Return. With one server, this is your Zulip account's Enter sends setting; with several, it starts from the first one's.")
        #endif
    }

    private var cacheLimitCaption: Text {
        Text("Attachments you open, share, or drag out stay on this device as long as message history is kept, up to this size; past it, the least recently used go first.")
    }

    #if os(macOS)
    /// A caption under a control, wrapped at the controls' column width.
    /// Left to size itself, a long one stretches that column — and the
    /// form with it — past the window's edges.
    private func caption(_ text: Text) -> some View {
        text
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: Self.captionWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static let captionWidth: CGFloat = 290

    private var macForm: some View {
        Form {
            Picker("App icon badge counts:", selection: $badgePolicy) {
                ForEach(BadgePolicy.allCases) { policy in
                    Text(policy.label).tag(policy.rawValue)
                }
            }
            .pickerStyle(.inline)
            Toggle("Show notifications for messages", isOn: $notificationsEnabled)
            notificationIssueRows
            Toggle("Show in menu bar", isOn: $showMenuBarExtra)
            caption(Text("Direct messages and mentions notify while Zephyr is running. (Zulip has no push service for desktop clients.)"))
            Divider()
                .padding(.vertical, 4)
            Picker("Sound for DMs and mentions:", selection: $personalSound) {
                soundOptions
            }
            Picker("Sound for other messages:", selection: $otherSound) {
                soundOptions
            }
            Toggle("Sound when your message is sent", isOn: $sendSound)
            caption(soundsCaption)
            Divider()
                .padding(.vertical, 4)
            readSettings
            Toggle("Channels above direct messages", isOn: $channelsAboveDMs)
            Toggle("Only the selected channel shows its topics", isOn: $topicsFollowSelection)
            Toggle("Muted channels and topics in Combined", isOn: $combinedShowsMuted)
            Toggle("Server name in window titles", isOn: $serverNameInTitles)
            Picker("Sort direct messages by:", selection: $dmSortOrder) {
                ForEach(DmSortOrder.allCases) { order in
                    Text(order.label).tag(order.rawValue)
                }
            }
            // LabeledContent splits the row like the pickers: caption in
            // the label column, value + arrows inline with the controls.
            // The count is its own text — as the stepper's label it was
            // laid out in the label column, pushing the caption out of
            // line with the rows around it.
            LabeledContent("Recent searches kept:") {
                HStack(spacing: 6) {
                    Text("\(recentSearchLimit)")
                        .monospacedDigit()
                    Stepper("Recent searches kept", value: $recentSearchLimit, in: 0...20)
                        .labelsHidden()
                }
            }
            caption(Text("0 hides the Recent Searches section."))
            Divider()
                .padding(.vertical, 4)
            Toggle("Return sends messages", isOn: returnSendsBinding)
            caption(returnSendsCaption)
            Divider()
                .padding(.vertical, 4)
            Picker("⌘-click opens:", selection: $commandClickOpensTab) {
                Text("New tab").tag(true)
                Text("New window").tag(false)
            }
            .pickerStyle(.radioGroup)
            caption(Text("Applies to a message's Go to Message arrow."))
            Divider()
                .padding(.vertical, 4)
            Picker("Keep message history for:", selection: $messageRetentionYears) {
                retentionOptions
            }
            caption(Text("Older messages are pruned from the offline archive on this device; starred messages are always kept. History on the server is unaffected."))
            Picker("Attachments cache:", selection: $mediaCacheLimitMB) {
                cacheLimitOptions
            }
            caption(cacheLimitCaption)
        }
        .padding(20)
        .onChange(of: messageRetentionYears) { applyRetention() }
        .onChange(of: mediaCacheLimitMB) { MediaFileCache.scheduleSweep() }
    }
    #else
    // Native grouped form: captions are section footers (the loose
    // caption/divider rows each drew their own separators).
    private var iosForm: some View {
        Form {
            Section {
                Picker("App icon badge counts", selection: $badgePolicy) {
                    ForEach(BadgePolicy.allCases) { policy in
                        Text(policy.label).tag(policy.rawValue)
                    }
                }
                Toggle("Show notifications for messages", isOn: $notificationsEnabled)
                notificationIssueRows
            } footer: {
                Text("Direct messages and mentions notify while Zephyr is running. (Zulip has no push service for desktop clients.)")
            }
            Section {
                Picker("DMs and mentions", selection: $personalSound) {
                    soundOptions
                }
                Picker("Other messages", selection: $otherSound) {
                    soundOptions
                }
                Toggle("When your message is sent", isOn: $sendSound)
            } header: {
                Text("Sounds")
            } footer: {
                soundsCaption
            }
            Section {
                readSettings
                Toggle("Channels above direct messages", isOn: $channelsAboveDMs)
                Toggle("Only the selected channel shows its topics", isOn: $topicsFollowSelection)
                Toggle("Muted channels and topics in Combined", isOn: $combinedShowsMuted)
                Toggle("Server name in window titles", isOn: $serverNameInTitles)
                Picker("Sort direct messages by", selection: $dmSortOrder) {
                    ForEach(DmSortOrder.allCases) { order in
                        Text(order.label).tag(order.rawValue)
                    }
                }
                Stepper(
                    "Recent searches kept: \(recentSearchLimit)",
                    value: $recentSearchLimit, in: 0...20)
                    .monospacedDigit()
            } footer: {
                Text("0 hides the Recent Searches section.")
            }
            Section {
                Toggle("Return sends messages", isOn: returnSendsBinding)
            } footer: {
                returnSendsCaption
            }
            Section {
                Picker("Keep message history for", selection: $messageRetentionYears) {
                    retentionOptions
                }
            } footer: {
                Text("Older messages are pruned from the offline archive on this device; starred messages are always kept. History on the server is unaffected.")
            }
            Section {
                Picker("Attachments cache", selection: $mediaCacheLimitMB) {
                    cacheLimitOptions
                }
            } footer: {
                cacheLimitCaption
            }
        }
        .onChange(of: messageRetentionYears) { applyRetention() }
        .onChange(of: mediaCacheLimitMB) { MediaFileCache.scheduleSweep() }
    }
    #endif
}

private struct AccountsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var showAddAccount = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            // The Mac's Settings is one page; this heads its first part.
            Text("Accounts")
                .font(.headline)
            #endif
            List {
                ForEach(
                    Array(model.global.accounts.enumerated()), id: \.element.id
                ) { _, account in
                    HStack(spacing: 10) {
                        // Unchecked = disconnected but signed in: no events,
                        // windows, menus, or notifications; the login stays.
                        Toggle(
                            "Enabled",
                            isOn: Binding(
                                get: { account.isEnabled },
                                set: { model.global.setAccountEnabled(account.id, enabled: $0) }))
                            .labelsHidden()
                            #if os(macOS)
                            .toggleStyle(.checkbox)
                            #endif
                            .help(
                                account.isEnabled
                                    ? "Disconnect this server (keeps the login)"
                                    : "Reconnect this server")
                        // ⌘N follows the enabled list (the Go menu's order);
                        // disabled accounts have no shortcut.
                        let enabledIndex = model.global.enabledAccounts
                            .firstIndex { $0.id == account.id }
                        if let enabledIndex, enabledIndex < 9 {
                            Text("⌘\(enabledIndex + 1)")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .leading)
                        } else {
                            Color.clear.frame(width: 30, height: 1)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.realmName ?? account.realmURL.host() ?? "?")
                                .font(.body.weight(.medium))
                            Text(account.email)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .opacity(account.isEnabled ? 1 : 0.5)
                        Spacer()
                        Button("Sign Out") {
                            Task { await model.signOut(accountId: account.id) }
                        }
                        .controlSize(.small)
                    }
                    .padding(.vertical, 3)
                }
                .onMove { fromOffsets, toOffset in
                    model.global.moveAccounts(fromOffsets: fromOffsets, toOffset: toOffset)
                }
            }
            #if os(macOS)
            // Inside the page's scroll view the list needs a height of
            // its own: its rows (44pt each, 10pt above and below), up to
            // six before it scrolls by itself.
            .frame(height: CGFloat(min(max(model.global.accounts.count, 1), 6)) * 44 + 20)
            #else
            .frame(minHeight: 160)
            #endif
            Text("Drag to reorder — ⌘1…⌘9 show a server in the front window. Every window can show a different server.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Add Account…") {
                showAddAccount = true
            }
        }
        .padding(20)
        .sheet(isPresented: $showAddAccount) {
            VStack(alignment: .trailing, spacing: 0) {
                HStack {
                    Spacer()
                    Button("Cancel") { showAddAccount = false }
                        .padding([.top, .trailing], 12)
                }
                // Scrollable with a real height: the sign-in form (SSO
                // buttons + fields) outgrew a content-sized sheet, cutting
                // off the bottom buttons.
                ScrollView {
                    LoginView()
                }
            }
            .frame(width: 500, height: 560)
        }
        .onChange(of: model.global.accounts.count) {
            showAddAccount = false
        }
    }
}
