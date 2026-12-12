import AppKit
import QuickLook
import SwiftUI
import DotChatCore

struct ChatView: View {
    @Bindable var model: ChatViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var visibleIDs: [String] = []
    @State private var isPrepending = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if model.showingSearch { searchBar }
            if let notice = model.notice, model.session != nil { noticeBar(notice) }
            if model.session != nil {
                transcript
                VStack(spacing: 8) {
                    if let activity = model.activity {
                        DotActivityView(activity: activity, dotName: model.session?.dot.displayName ?? "Your Dot")
                    }
                    ComposerView(model: model)
                    HStack {
                        if model.isSending {
                            ProgressView().controlSize(.mini)
                            Text("Sending…").font(.caption).foregroundStyle(.secondary)
                            Button("Cancel") { model.cancelDelivery() }.buttonStyle(.plain).font(.caption)
                        } else {
                            Text(model.isDemo ? "Demo · Messages stay in this preview" : "Return to send · Shift–Return for a new line")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer()
                    }.padding(.horizontal, 4)
                }.padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 13)
            } else {
                connectionView
            }
        }
        .background(ChatPalette.background(colorScheme))
        .frame(minWidth: 560, minHeight: 480)
        .toolbar { toolbar }
        .quickLookPreview($model.previewURL)
        .background(ChatWindowConfiguration(savesFrame: !model.isDemo))
        .task { await model.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !model.isConnecting, model.session != nil else { return }
            Task { await model.refresh() }
        }
        .onChange(of: model.showingSearch) { _, shown in searchFocused = shown }
        .accessibilityIdentifier("chatWindow")
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search downloaded messages", text: $model.searchText)
                .textFieldStyle(.plain).focused($searchFocused)
                .accessibilityIdentifier("conversationSearch")
            if !model.searchText.isEmpty {
                Text("\(model.messages.count) results").font(.caption).foregroundStyle(.secondary)
            }
            Button { model.showingSearch = false; model.searchText = ""; model.focusRequest = UUID() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }.buttonStyle(.plain).help("Close search")
        }.padding(.horizontal, 25).padding(.vertical, 11)
            .background(.primary.opacity(0.025))
            .overlay(alignment: .bottom) { Divider() }
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: model.status == .connected ? "info.circle" : "wifi.exclamationmark")
                .foregroundStyle(.secondary)
            Text(text).font(.callout).textSelection(.enabled)
            Spacer(minLength: 10)
            if model.status != .connected {
                Button("Reconnect") { Task { await model.connect() } }.buttonStyle(.borderless)
                    .disabled(model.isConnecting)
            }
            Button { model.notice = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss")
        }.padding(.horizontal, 24).padding(.vertical, 11)
            .background(.primary.opacity(0.035))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 13) {
                    if model.snapshot?.olderCursor != nil {
                        Button {
                            Task { await loadOlder(proxy: proxy) }
                        } label: {
                            HStack(spacing: 7) {
                                if model.isLoadingOlder { ProgressView().controlSize(.mini) }
                                Text(model.isLoadingOlder ? "Loading earlier messages…" : "Load earlier messages")
                            }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain).disabled(model.isLoadingOlder)
                        .padding(.vertical, 10)
                        .onAppear {
                            if !model.isNearBottom { Task { await loadOlder(proxy: proxy) } }
                        }
                    }
                    if model.messages.isEmpty {
                        ContentUnavailableView(model.searchText.isEmpty ? "Say hello" : "No matching messages",
                            systemImage: model.searchText.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass",
                            description: Text(model.searchText.isEmpty ? "Your conversation starts with a message." : "Search includes messages downloaded on this Mac."))
                            .padding(.vertical, 70)
                    }
                    ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, message in
                        let previous = index > 0 ? model.messages[index - 1] : nil
                        VStack(spacing: 13) {
                            if previous == nil || !Calendar.current.isDate(message.createdAt, inSameDayAs: previous!.createdAt) {
                                Text(message.createdAt, format: .dateTime.month(.wide).day())
                                    .font(.caption.weight(.medium)).foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                            }
                            MessageRow(message: message,
                                startsGroup: previous?.senderID != message.senderID || message.createdAt.timeIntervalSince(previous!.createdAt) > 180,
                                model: model)
                        }.id(message.id)
                    }
                    Color.clear.frame(height: 1).id("conversation-bottom")
                }
                .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 6)
                .scrollTargetLayout()
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollTargetVisibilityChange(idType: String.self) { ids in visibleIDs = ids }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height < 130
            } action: { _, nearBottom in
                model.isNearBottom = nearBottom
                if nearBottom { model.hasNewMessages = false }
            }
            .onChange(of: model.scrollToLatestRequest) { _, _ in scrollToBottom(proxy) }
            .onChange(of: model.messages.count) { old, new in
                if !isPrepending && model.isNearBottom && new >= old { scrollToBottom(proxy) }
            }
            .overlay(alignment: .bottom) {
                if model.hasNewMessages {
                    Button {
                        model.isNearBottom = true; model.hasNewMessages = false
                        scrollToBottom(proxy)
                    } label: {
                        Label("New messages", systemImage: "arrow.down").font(.callout.weight(.medium))
                            .padding(.horizontal, 13).padding(.vertical, 8)
                    }
                    .buttonStyle(.plain).background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.primary.opacity(0.08))).padding(.bottom, 10)
                }
            }
        }
    }

    private func loadOlder(proxy: ScrollViewProxy) async {
        guard !isPrepending else { return }
        let first = model.messages.first { visibleIDs.contains($0.id) }?.id
        isPrepending = true
        await model.loadOlder()
        if let first { proxy.scrollTo(first, anchor: .top) }
        isPrepending = false
    }
    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        if reduceMotion { proxy.scrollTo("conversation-bottom", anchor: .bottom) }
        else { withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("conversation-bottom", anchor: .bottom) } }
    }

    private var connectionView: some View {
        VStack(spacing: 20) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(Color.accentColor.opacity(0.10)).frame(width: 82, height: 82)
                Image(systemName: "bubble.left.fill").font(.system(size: 36, weight: .medium)).foregroundStyle(Color.accentColor)
            }.accessibilityHidden(true)
            VStack(spacing: 9) {
                Text("Your Dot, a little closer.").font(.system(size: 25, weight: .semibold))
                Text("A focused space for the conversations\nand work you share with your Dot.")
                    .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3)
            }
            if model.isConnecting {
                ProgressView("Connecting to ChatGPT…").controlSize(.small).padding(.top, 6)
            } else {
                VStack(spacing: 12) {
                    if let notice = model.notice {
                        Text(notice).font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: 360)
                    }
                    if !model.isDemo {
                        Button(model.isSigningIn ? "I’ve signed in — Reconnect" : "Sign in with ChatGPT") {
                            if model.isSigningIn { Task { await model.connect() } }
                            else { Task { await model.signIn() } }
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                            .accessibilityIdentifier("signInWithChatGPT")
                    }
                    Button("Reconnect") { Task { await model.connect() } }
                        .buttonStyle(.borderless).accessibilityIdentifier("reconnect")
                    if !model.isDemo {
                        HStack(spacing: 12) {
                            Button("Copy login command") { model.copyLoginCommand() }
                            Button("Open ChatGPT") { model.openChatGPT() }
                        }.font(.caption).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if !model.isDemo {
                Text("Uses your installed Codex CLI and existing ChatGPT account.")
                    .font(.caption).foregroundStyle(.tertiary).padding(.bottom, 20)
            }
        }.padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 9) {
                AvatarView(name: model.session?.dot.displayName ?? "Dot", url: model.session?.dot.avatarURL, size: 31, isDot: true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(model.session?.dot.displayName ?? "Your Dot").font(.headline)
                            .lineLimit(1).truncationMode(.tail)
                        if model.isDemo { Text("DEMO").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 2).background(.primary.opacity(0.06), in: Capsule()) }
                    }
                    Text(model.statusLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(minWidth: 112, maxWidth: 180, alignment: .leading)
            }.padding(.horizontal, 6).fixedSize(horizontal: true, vertical: false)
                .accessibilityElement(children: .combine)
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            Button { model.openChatGPT() } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 16)).frame(width: 32, height: 32)
            }
                .help("Open your Dot in ChatGPT").accessibilityLabel("Open in ChatGPT")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if let user = model.session?.user {
                    Text(user.name)
                    Divider()
                }
                SettingsLink { Label("Settings…", systemImage: "gearshape") }
                Button("Reconnect", systemImage: "arrow.clockwise") { Task { await model.connect() } }
                if model.session != nil {
                    Divider()
                    Button("Disconnect dotChat", systemImage: "rectangle.portrait.and.arrow.right") {
                        Task { await model.disconnect() }
                    }
                }
            } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 16)).frame(width: 32, height: 32)
            }
            // Let the toolbar apply its native menu style. A borderless,
            // intrinsic-sized menu can crop its symbol at the shared bezel edge.
            .menuIndicator(.hidden)
            .help("Account and settings").accessibilityLabel("Account and settings")
            .accessibilityIdentifier("accountMenu")
        }.visibilityPriority(.high)
    }
}

private struct MessageRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let message: Message
    let startsGroup: Bool
    @Bindable var model: ChatViewModel
    private var isUser: Bool { message.role == .user }
    private var isSystem: Bool { message.role == .system }
    private var senderName: String {
        isUser ? (model.session?.user.name ?? "You") : isSystem ? "System" : (model.session?.dot.displayName ?? "Dot")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isUser { Spacer(minLength: 95) }
            else {
                if startsGroup {
                    AvatarView(name: senderName, url: isSystem ? nil : model.session?.dot.avatarURL, size: 28, isDot: !isSystem)
                } else { Color.clear.frame(width: 28, height: 1) }
            }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 5) {
                if startsGroup {
                    HStack(spacing: 7) {
                        Text(senderName)
                            .fontWeight(.medium)
                        Text(message.createdAt, format: .dateTime.hour().minute()).foregroundStyle(.tertiary)
                    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 3)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if !message.text.isEmpty {
                        if isUser {
                            Text(message.text).textSelection(.enabled).lineSpacing(3)
                        } else {
                            MarkdownMessageView(source: message.text).lineSpacing(3)
                        }
                    }
                    ForEach(message.attachments) { attachment in
                        AttachmentCard(attachment: attachment, model: model)
                    }
                }
                .font(.system(size: 14))
                .padding(.horizontal, 15).padding(.vertical, 12)
                .background(isUser ? Color.accentColor.opacity(0.105) : ChatPalette.reply(colorScheme), in: RoundedRectangle(cornerRadius: 15))
                .frame(maxWidth: 610, alignment: isUser ? .trailing : .leading)
                .contextMenu {
                    Button("Copy message", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.text, forType: .string)
                    }
                }
                if isUser, message.delivery != .sent { deliveryLabel }
            }
            if !isUser { Spacer(minLength: 65) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .accessibilityElement(children: .contain)
    }
    private var deliveryLabel: some View {
        HStack(spacing: 6) {
            switch message.delivery {
            case .sending:
                Text("Sending…")
            case .uncertain:
                Image(systemName: "questionmark.circle")
                Text("Delivery unconfirmed")
            case .failed:
                Image(systemName: "exclamationmark.circle")
                Text("Not sent")
            case .sent: EmptyView()
            }
            if message.delivery != .sending, let request = message.requestID {
                Button("Check and retry") { model.retry(request) }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .disabled(model.isSending || model.status != .connected)
                if message.delivery == .failed {
                    Button("Edit") { model.editFailed(request) }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                        .disabled(model.isSending || !model.draft.isEmpty || !model.draftAttachments.isEmpty)
                }
            }
        }.font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 3)
    }
}

private struct AttachmentCard: View {
    let attachment: AttachmentReference
    @Bindable var model: ChatViewModel
    var body: some View {
        Button { Task { await model.preview(attachment) } } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let data = model.thumbnailData[attachment.id], let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                HStack(spacing: 9) {
                    Image(systemName: attachment.kind == .thread || attachment.kind == .unsupported ? "arrow.up.right.square" : attachment.kind == .image ? "photo" : "doc")
                        .font(.system(size: 19)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.name).font(.callout.weight(.medium)).lineLimit(1)
                        Text(attachment.kind == .thread || attachment.kind == .unsupported ? "Review in ChatGPT" : attachment.mimeType ?? "Attachment")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                }
            }.padding(10).background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.06)))
        }
        .buttonStyle(.plain).help("Preview \(attachment.name)")
        .task(id: attachment.id) { await model.loadThumbnail(attachment) }
        .contextMenu {
            Button("Preview", systemImage: "eye") { Task { await model.preview(attachment) } }
            if attachment.fileID != nil {
                Button("Save As…", systemImage: "square.and.arrow.down") { Task { await model.saveAttachment(attachment) } }
            }
        }
    }
}

private struct ChatWindowConfiguration: NSViewRepresentable {
    let savesFrame: Bool
    func makeNSView(context: Context) -> NSView {
        let view = ChatWindowView()
        view.savesFrame = savesFrame
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.titleVisibility = .hidden
    }
}

private final class ChatWindowView: NSView {
    var savesFrame = false
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.titleVisibility = .hidden
        if savesFrame { window.setFrameAutosaveName("dotChatMainWindow") }
    }
}
