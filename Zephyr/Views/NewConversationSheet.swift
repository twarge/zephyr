import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import ZulipAPI
import ZulipContent
import ZulipModel

/// How the new-conversation sheet is opened: the full ⌘N flow (people or
/// channel+topic), or scoped to people only — from the sidebar's "+" or a DM
/// transcript's "Add People…" (pre-seeded with the current participants;
/// Zulip DM membership is immutable, so that starts a new conversation).
enum NewConversationMode: Identifiable {
    case general
    case directMessage(initialUsers: [User])

    var id: String {
        switch self {
        case .general:
            return "general"
        case .directMessage(let users):
            return "dm-\(users.map { String($0.userId) }.joined(separator: ","))"
        }
    }
}

/// The ⌘N flow: pick people (DM, multi-select) or a channel + topic, write
/// the first message, send — then land in the conversation.
struct NewConversationSheet: View {
    let store: PerAccountStore
    @Binding var selection: Destination?
    let peopleOnly: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(KeyboardRouter.self) private var keys
    @State private var query = ""
    @State private var selectedUsers: [User]
    @State private var selectedChannel: Subscription?
    @State private var topicText = ""
    @State private var messageText = ""
    /// The editor's caret, for ⌘] / ⌘[ list indenting.
    @State private var messageSelection: TextSelection?
    @FocusState private var queryFocused: Bool
    @FocusState private var messageFocused: Bool
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var activeUploads = 0
    @State private var showPreview = false
    @State private var previewContent: MessageContent?
    @State private var previewRequest: PerAccountStore.PreviewRequest?
    @State private var previewTask: Task<Void, Never>?

    // The compose bar's control metrics (touch-sized on iOS); the
    // suggestion list and editor cap/shrink so everything fits a medium
    // iPhone sheet.
    #if os(macOS)
    private nonisolated static let attachIconSize: CGFloat = 16
    private nonisolated static let sendIconSize: CGFloat = 24
    private nonisolated static let columnSpacing: CGFloat = 10
    private nonisolated static let suggestionsMaxHeight: CGFloat = 240
    private nonisolated static let editorMinHeight: CGFloat = 120
    #else
    private nonisolated static let attachIconSize: CGFloat = 22
    private nonisolated static let sendIconSize: CGFloat = 34
    private nonisolated static let columnSpacing: CGFloat = 0
    private nonisolated static let suggestionsMaxHeight: CGFloat = 180
    private nonisolated static let editorMinHeight: CGFloat = 80
    #endif

    init(
        store: PerAccountStore, selection: Binding<Destination?>,
        mode: NewConversationMode = .general
    ) {
        self.store = store
        _selection = selection
        switch mode {
        case .general:
            peopleOnly = false
            _selectedUsers = State(initialValue: [])
        case .directMessage(let initialUsers):
            peopleOnly = true
            _selectedUsers = State(initialValue: initialUsers)
        }
    }

    private var userSuggestions: [User] {
        guard selectedChannel == nil else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return ComposeRanking.topUsers(
            store.users.values.lazy.filter { user in
                user.isActive != false
                    && !selectedUsers.contains(where: { $0.userId == user.userId })
            },
            matching: trimmed, limit: 5,
            conversationRecency: [:],
            dmRecency: store.conversations.dmRecencyByUser)
    }

    private var channelSuggestions: [Subscription] {
        guard !peopleOnly, selectedUsers.isEmpty, selectedChannel == nil else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return ComposeRanking.topChannels(
            store.subscriptions.values, matching: trimmed, limit: 5,
            currentStreamId: nil,
            recency: store.conversations.channelRecency)
    }

    private var destination: SendDestination? {
        if let channel = selectedChannel {
            return store.topicsPolicy(streamId: channel.streamId)
                .composeDestination(streamId: channel.streamId, typedTopic: topicText)
        }
        guard !selectedUsers.isEmpty else { return nil }
        return .dm(userIds: selectedUsers.map(\.userId))
    }

    private var canSend: Bool {
        destination != nil
            && !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // Sending waits for uploads: their [name](url) references only
            // land in the text when the upload finishes.
            && activeUploads == 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(peopleOnly ? "New Direct Message" : "New Conversation")
                .font(.headline)

            // Recipient line: chips + search field.
            HStack(spacing: 6) {
                Text("To:")
                    .foregroundStyle(.secondary)
                if let channel = selectedChannel {
                    chip("#\(channel.name)") {
                        selectedChannel = nil
                        topicText = ""
                    }
                }
                ForEach(selectedUsers, id: \.userId) { user in
                    chip(user.fullName) {
                        selectedUsers.removeAll { $0.userId == user.userId }
                    }
                }
                TextField(
                    selectedUsers.isEmpty && selectedChannel == nil
                        ? (peopleOnly ? "Person" : "Person or #channel") : "Add person",
                    text: $query)
                    .textFieldStyle(.plain)
                    .focused($queryFocused)
            }
            .padding(8)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))

            if !userSuggestions.isEmpty || !channelSuggestions.isEmpty {
                // Scrollable, height-capped: ten rows of matches would
                // otherwise crowd the editor off an iPhone sheet.
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(channelSuggestions) { channel in
                            suggestionButton(
                                label: "#\(channel.name)", icon: "number"
                            ) {
                                selectedChannel = channel
                                selectedUsers = []
                                query = ""
                            }
                        }
                        ForEach(userSuggestions, id: \.userId) { user in
                            suggestionButton(
                                label: user.userId == store.selfUserId
                                    ? "\(user.fullName) (you)" : user.fullName,
                                icon: "person"
                            ) {
                                selectedUsers.append(user)
                                selectedChannel = nil
                                query = ""
                            }
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: Self.suggestionsMaxHeight)
                .scrollBounceBehavior(.basedOnSize)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }

            if let channel = selectedChannel,
               store.topicsPolicy(streamId: channel.streamId).allowsNamedTopics {
                // The compose bar's popover-style card. It drops downward
                // here — that's where this sheet has room (message field +
                // buttons) — capped so the sheet's bounds never clip it.
                TopicAutocompleteField(
                    store: store, streamId: channel.streamId, topic: $topicText,
                    prompt: store.topicsPolicy(streamId: channel.streamId).allowsEmptyTopic
                        ? "general chat" : "Topic",
                    maxSuggestions: 5)
                    .frame(maxWidth: 280)
                    .zIndex(1)
            }

            // The compose bar's expanded-mode editor: rounded editor with
            // the trailing control column — file, photo, preview, send.
            // No Cancel/Send row: the column sends, the sheet dismisses.
            HStack(alignment: .bottom, spacing: 8) {
                editor
                VStack(spacing: Self.columnSpacing) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Image(systemName: "paperclip")
                            .font(.system(size: Self.attachIconSize))
                            .foregroundStyle(.secondary)
                            .touchTarget()
                    }
                    .buttonStyle(.plain)
                    .help("Attach files")
                    .fileImporter(
                        isPresented: $showFileImporter,
                        allowedContentTypes: [.item],
                        allowsMultipleSelection: true
                    ) { result in
                        guard case .success(let urls) = result else { return }
                        for url in urls {
                            upload(fileURL: url)
                        }
                    }
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: 10,
                        matching: .any(of: [.images, .videos])
                    ) {
                        Image(systemName: "photo")
                            .font(.system(size: Self.attachIconSize))
                            .foregroundStyle(.secondary)
                            .touchTarget()
                    }
                    .buttonStyle(.plain)
                    .help("Attach photos or videos")
                    Button {
                        togglePreview()
                    } label: {
                        Image(systemName: showPreview ? "eye.slash" : "eye")
                            .font(.system(size: Self.attachIconSize))
                            .foregroundStyle(.secondary)
                            .touchTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(!showPreview
                        && messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help(showPreview ? "Back to editing" : "Preview as it will send")
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: Self.sendIconSize))
                            .foregroundStyle(
                                canSend ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                            .touchTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Send (⌘Return)")
                }
            }
            if activeUploads > 0 {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Uploading…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .padding(.top, 8)
        #if os(macOS)
        .frame(width: 460)
        #endif
        .onAppear {
            queryFocused = true
            // ⌘] / ⌘[ come here, not to the compose bar, while this is up.
            keys.sheetListIndent = { increase in
                indentList(increase)
            }
        }
        .onDisappear { keys.sheetListIndent = nil }
        .onChange(of: photoPickerItems) {
            guard !photoPickerItems.isEmpty else { return }
            uploadPickedPhotos()
        }
    }

    /// The message editor (or its server-rendered preview), styled like
    /// the compose bar's expanded mode.
    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if showPreview {
                ScrollView {
                    Group {
                        if let previewContent {
                            MessageContentView(
                                content: previewContent, connection: store.connection)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .onChange(of: store.previewEmbeds) { applyPreviewEmbeds() }
                // Tapping the preview returns to editing.
                .contentShape(.rect)
                .onTapGesture { togglePreview() }
                .help("Tap to edit")
            } else {
                if messageText.isEmpty {
                    Text("Message")
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $messageText, selection: $messageSelection)
                    .scrollContentBackground(.hidden)
                    .font(.body)
                    .padding(.horizontal, 5)
                    #if os(macOS)
                    .padding(.top, 8)
                    .padding(.bottom, 1)
                    #else
                    .padding(.vertical, 1)
                    #endif
                    .focused($messageFocused)
            }
        }
        .frame(minHeight: Self.editorMinHeight, maxHeight: .infinity)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private func chip(_ label: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.callout)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(.tint.opacity(0.15), in: .capsule)
    }

    private func suggestionButton(
        label: String, icon: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// ⌘] / ⌘[ in a list item, as in the compose bar: false when the
    /// editor isn't focused or its selection touches no list item.
    private func indentList(_ increase: Bool) -> Bool {
        guard messageFocused, !showPreview,
              let edit = ComposeListIndent.edit(
                messageText, selection: messageSelection, increase: increase)
        else { return false }
        if edit.text != messageText {
            messageText = edit.text
        }
        messageSelection = TextSelection(range: edit.selection)
        return true
    }

    // MARK: Attachments and preview (the compose bar's behavior)

    private func upload(fileURL: URL) {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        guard let data = try? Data(contentsOf: fileURL) else {
            if scoped { fileURL.stopAccessingSecurityScopedResource() }
            return
        }
        if scoped { fileURL.stopAccessingSecurityScopedResource() }
        upload(data: data, filename: fileURL.lastPathComponent)
    }

    private func uploadPickedPhotos() {
        let items = photoPickerItems
        photoPickerItems = []
        for pick in items {
            Task {
                guard let data = try? await pick.loadTransferable(type: Data.self)
                else { return }
                let ext = pick.supportedContentTypes.first?
                    .preferredFilenameExtension ?? "jpeg"
                let stamp = UUID().uuidString.prefix(8)
                upload(data: data, filename: "photo-\(stamp).\(ext)")
            }
        }
    }

    /// Uploads and appends the `[filename](url)` reference to the draft
    /// (images/audio embed with a leading "!").
    private func upload(data: Data, filename: String) {
        activeUploads += 1
        let connection = store.connection
        let fileExtension = (filename as NSString).pathExtension.lowercased()
        let mimeType = UTType(filenameExtension: fileExtension)?.preferredMIMEType
            ?? "application/octet-stream"
        Task {
            defer { activeUploads -= 1 }
            guard let path = try? await connection.uploadFile(
                data, filename: filename, mimeType: mimeType, progress: { _ in })
            else { return }
            let linkPath = path.replacingOccurrences(of: " ", with: "%20")
            let embed = mimeType.hasPrefix("image/") || mimeType.hasPrefix("audio/")
            let reference = "\(embed ? "!" : "")[\(filename)](\(linkPath))"
            messageText = messageText.isEmpty
                ? reference : "\(messageText)\n\(reference)"
        }
    }

    /// Server-rendered preview (POST /messages/render): exactly what will
    /// send, through the production renderer.
    private func togglePreview() {
        showPreview.toggle()
        previewTask?.cancel()
        guard showPreview else { return }
        previewContent = nil
        let request = store.previewRequest(for: messageText)
        previewRequest = request
        let connection = store.connection
        previewTask = Task {
            let html = (try? await connection.renderMessage(content: request.content)) ?? ""
            guard !Task.isCancelled else { return }
            // Link previews fetched meanwhile can beat the reply.
            previewContent = ContentParser.parse(
                html: store.previewEmbedsHTML(for: request)
                    ?? (html.isEmpty ? "<p><em>Preview unavailable (offline?)</em></p>" : html))
        }
    }

    /// Link previews the server fetched after rendering (Zulip 13+) swap in
    /// while the preview still shows that draft.
    private func applyPreviewEmbeds() {
        guard showPreview, let previewRequest,
              let html = store.previewEmbedsHTML(for: previewRequest)
        else { return }
        previewContent = ContentParser.parse(html: html)
    }

    private func send() {
        guard canSend, let destination else { return }
        store.send(
            messageText.trimmingCharacters(in: .whitespacesAndNewlines), to: destination)
        switch destination {
        case .topic(let streamId, let topic):
            selection = .conversation(.topic(streamId: streamId, topic: topic))
        case .dm(let userIds):
            selection = .conversation(
                Unreads.dmKey(participantIds: userIds, selfUserId: store.selfUserId))
        }
        dismiss()
    }
}
