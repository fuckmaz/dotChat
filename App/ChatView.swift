import AppKit
import QuickLook
import UniformTypeIdentifiers
import Network
import SwiftUI
import DotChatCore

struct ChatView: View {
    @AppStorage(ChatTextSize.preferenceKey) private var textSize = ChatTextSize.standard.rawValue
    @AppStorage("sendWithCommandReturn") private var sendWithCommandReturn = false
    @State private var highlightedMessageID: String?
    @Bindable var model: ChatViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    // Visibility is sampled only when a navigation command runs.
    // Avoid invalidating the entire transcript on every scrolling frame.
    private final class VisibleRows {
        var ids = Set<String>()
        var userScrolling = false
        var reachedTop = false
        var pendingAnchor: String?
    }

    private struct TranscriptLayout: Equatable {
        let contentHeight: CGFloat
        let viewportHeight: CGFloat
        let viewportWidth: CGFloat
        let atBottom: Bool
        let nearTop: Bool

        init(_ geometry: ScrollGeometry) {
            contentHeight = geometry.contentSize.height
            viewportHeight = geometry.containerSize.height
            viewportWidth = geometry.containerSize.width
            nearTop = geometry.contentOffset.y + geometry.contentInsets.top <= 56
            // The visible rect includes the space behind the composer.
            atBottom = contentHeight + geometry.contentInsets.bottom - geometry.visibleRect.maxY <= 3
        }
    }
    @State private var earlierRequest: UUID?
    @State private var followingWidth: CGFloat?
    @State private var trackingViewport = false
    @State private var visibleRows = VisibleRows()
    @State private var beforeSearchAnchorID: String?
    @State private var searchStartedAtBottom = true

    var body: some View {
        Group {
            if let session = model.session {
                transcript
                    .id(session.conversationKey)
                    .safeAreaBar(edge: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            // Keep the AppKit field mounted so the shortcut can hand
                            // off keyboard input before SwiftUI's next layout pass.
                            searchBar
                                .frame(height: model.showingSearch ? nil : 0)
                                .clipped()
                                .allowsHitTesting(model.showingSearch)
                                .accessibilityHidden(!model.showingSearch)
                            if let notice = model.notice { noticeBar(notice) }
                        }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) { composerBar.background(ChatPalette.background(colorScheme)) }
            } else {
                connectionView
            }
        }
        .environment(\.chatBodyFontSize, ChatTextSize.resolved(textSize).points)
        .background(ChatPalette.background(colorScheme))
        .frame(minWidth: 400, minHeight: 480)
        .toolbar { toolbar }
        .task(id: model.historyRange) {
            guard model.historyRange != .forever else { return }
            while !Task.isCancelled {
                model.updateHistoryCutoff()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .quickLookPreview($model.previewURL)
        .sheet(isPresented: $model.showingPrompts) { PromptManager(library: model.prompts) }
        .sheet(item: $model.libraryTab) { ConversationLibrary(tab: $0, model: model) }
        .sheet(item: $model.presentedThread) { parent in
            ReplyThreadView(parentID: parent.id, model: model)
        }
        // The connection belongs to the model. A privacy lock can unmount this
        // view while the initial connection is still in progress.
        .onAppear { Task { await model.start() } }
        .task(id: model.status == .connected ? model.session?.conversationKey : nil) {
            guard !model.isDemo, model.status == .connected, model.session != nil else { return }
            guard model.showSendHint else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            model.showSendHint = false
        }
        .task {
            guard !model.isDemo else { return }
            await watchNetworkRecovery()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !model.isConnecting, model.session != nil else { return }
            model.markReadIfVisible()
            Task { await model.refreshOrReconnect() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            guard !model.isDemo, model.session != nil else { return }
            Task { await model.refreshOrReconnect() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.markReadIfVisible()
        }
        .onChange(of: model.libraryTab) { _, _ in model.markReadIfVisible() }
        .accessibilityIdentifier("chatWindow")
    }

    private func watchNetworkRecovery() async {
        let monitor = NWPathMonitor()
        let (changes, continuation) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { path in continuation.yield(path.status == .satisfied) }
        continuation.onTermination = { _ in monitor.cancel() }
        monitor.start(queue: DispatchQueue(label: "dotChat.networkRecovery"))
        defer { monitor.cancel() }
        var previous: Bool?
        for await available in changes {
            if previous == false, available, model.session != nil {
                await model.refreshOrReconnect()
            }
            previous = available
        }
    }

    private var composerBar: some View {
        VStack(spacing: 9) {
            if let activity = model.activity {
                DotActivityView(activity: activity, dotName: model.session?.dot.displayName ?? "Your Dot")
            }
            ComposerView(model: model)
            if model.isDemo || model.showSendHint || model.isSending || model.isConnecting || model.status != .connected {
                HStack {
                    if model.isSending {
                        if model.uploadProgress.isEmpty {
                            ProgressView().controlSize(.mini)
                            Text("Sending…").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Uploading attachments…").font(.caption).foregroundStyle(.secondary)
                        }
                        Button("Cancel") { model.cancelDelivery() }.buttonStyle(.plain).font(.caption)
                    } else if model.status != .connected || model.isConnecting {
                        Text(model.isConnecting || model.status == .reconnecting
                             ? "Reconnecting — you can keep writing" : "Offline — you can keep writing")
                            .font(.caption).foregroundStyle(.secondary)
                        if model.notice == nil {
                            Button("Reconnect") { Task { await model.connect() } }
                                .buttonStyle(.plain).font(.caption).disabled(model.isConnecting || model.isSending)
                        }
                        if let sync = model.lastSynced, !model.isDemo {
                            Spacer(minLength: 4)
                            Text("Synced " + sync.formatted(date: .omitted, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary).fixedSize()
                        }
                    } else {
                        Text(model.isDemo ? "Demo · Messages stay in this preview" :
                             sendWithCommandReturn ? "Command–Return to send" : "Return to send · Shift–Return for a new line")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(.horizontal, 4)
            }
        }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 13)
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                ConversationFindField(model: model, request: model.searchFocusRequest, query: model.searchText)
                    .layoutPriority(1)
                    .help("Find message text and attachment names downloaded on this Mac.")
                    .accessibilityIdentifier("conversationSearch")
                if model.hasSearchCriteria {
                    Text(model.searchResultLabel).font(.caption).foregroundStyle(.secondary)
                        .fixedSize().monospacedDigit().accessibilityLabel(model.searchResultLabel)
                }
                Button { model.moveSearchResult(forward: false) } label: { Image(systemName: "chevron.up") }
                    .help("Previous match (Shift–Command–G)").accessibilityLabel("Previous match")
                    .disabled(model.searchResultIDs.isEmpty)
                Button { model.moveSearchResult(forward: true) } label: { Image(systemName: "chevron.down") }
                    .help("Next match (Command–G)").accessibilityLabel("Next match")
                    .disabled(model.searchResultIDs.isEmpty)
                Button { model.closeSearch() } label: { Image(systemName: "xmark") }
                    .help("Close find (Escape)").accessibilityLabel("Close find")
            }
            HStack(spacing: 10) {
                Menu {
                    Toggle("Attachments only", isOn: $model.searchAttachmentsOnly)
                    Toggle("Filter by date", isOn: Binding(
                        get: { model.searchDate != nil },
                        set: { model.searchDate = $0 ? .now : nil }))
                } label: { Label("Filters", systemImage: "line.3.horizontal.decrease") }
                .fixedSize()
                if model.searchDate != nil {
                    DatePicker("Message date", selection: Binding(
                        get: { model.searchDate ?? .now }, set: { model.searchDate = $0 }),
                        displayedComponents: .date)
                    .labelsHidden()
                    .accessibilityLabel("Message date")
                }
                if model.searchAttachmentsOnly {
                    Image(systemName: "paperclip").accessibilityLabel("Attachments only")
                }
                Spacer(minLength: 0)
                if let status = model.earlierSearchStatus {
                    Text(status).foregroundStyle(.secondary).lineLimit(1)
                }
                if let task = model.earlierSearchTask {
                    ProgressView().controlSize(.mini)
                    Button("Stop") { task.cancel() }
                } else if model.hasEarlierHistory {
                    Button("Search Earlier") { model.searchEarlierHistory() }
                        .disabled(!model.hasSearchCriteria || model.isLoadingOlder || model.status != .connected)
                }
            }.font(.caption)
        }.buttonStyle(.borderless)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .chatGlassSurface(cornerRadius: 20)
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 6)
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: model.status == .connected ? "info.circle" : "wifi.exclamationmark")
                .foregroundStyle(.secondary)
            Text(text).font(.callout).textSelection(.enabled).lineLimit(3).help(text)
            Spacer(minLength: 10)
            if model.status != .connected {
                Button("Reconnect") { Task { await model.connect() } }.buttonStyle(.borderless)
                    .disabled(model.isConnecting || model.isSending)
            }
            Button { model.notice = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss")
        }.padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 20).padding(.vertical, 6)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            let messages = model.messages
            let activeResultID = model.activeSearchResultID
            let query = model.showingSearch ? model.searchText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 13) {
                    if model.hasEarlierHistory {
                        Button {
                            Task { await loadOlder() }
                        } label: {
                            HStack(spacing: 7) {
                                if model.isLoadingOlder { ProgressView().controlSize(.mini) }
                                Text(model.isLoadingOlder ? "Loading earlier messages…" : "Load earlier messages")
                            }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain).disabled(!model.canPageHistory)
                        .padding(.vertical, 10)
                    }
                    if model.reachedHistoryLimit {
                        Text("Showing messages from the \(model.historyRange.title.lowercased()). Change in Settings → Storage.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                    if messages.isEmpty && model.reachedHistoryLimit {
                        ContentUnavailableView("No messages in this range", systemImage: "calendar")
                            .padding(.vertical, 70)
                    } else if messages.isEmpty {
                        let searching = model.showingSearch && model.hasSearchCriteria
                        ContentUnavailableView(searching ? "No matching messages" : "Say hello",
                            systemImage: searching ? "magnifyingglass" : "bubble.left.and.bubble.right",
                            description: Text(searching ? "Search includes messages downloaded on this Mac." : "Your conversation starts with a message."))
                            .padding(.vertical, 70)
                    }
                    ForEach(messages.enumerated(), id: \.element.id) { index, message in
                        let previous = index > 0 ? messages[index - 1] : nil
                        let newDay = previous.map { !Calendar.current.isDate(message.createdAt, inSameDayAs: $0.createdAt) } ?? true
                        let startsGroup = newDay || model.firstUnreadID == message.id || previous.map {
                            $0.senderID != message.senderID || message.createdAt.timeIntervalSince($0.createdAt) > 180
                        } ?? true
                        VStack(spacing: 13) {
                            if newDay {
                                Text(message.createdAt, format: .dateTime.month(.wide).day())
                                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                            }
                            if model.firstUnreadID == message.id {
                                Text("New replies")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(maxWidth: .infinity)
                            }
                            MessageRow(message: message,
                                isSearchResult: activeResultID == message.id || highlightedMessageID == message.id,
                                startsGroup: startsGroup,
                                model: model)
                        }.id(message.id)
                        .onScrollVisibilityChange { visible in
                            if visible { visibleRows.ids.insert(message.id) }
                            else { visibleRows.ids.remove(message.id) }
                        }
                        .onDisappear { visibleRows.ids.remove(message.id) }
                    }
                    Color.clear.frame(height: 7).id("conversation-bottom")
                }
                .environment(\.findPhrase, query)
                .padding(.horizontal, 20).padding(.top, 14)
            }
            .clipped()
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            // Let the scroll view keep the bottom anchored during layout, including
            // same-ID edits, late thumbnails, composer growth and window resizing.
            .defaultScrollAnchor(model.isNearBottom && !model.showingSearch ? .bottom : nil, for: .sizeChanges)
            .onScrollPhaseChange { _, phase in
                visibleRows.userScrolling = phase == .interacting || phase == .decelerating
                if visibleRows.userScrolling { followingWidth = nil }
                // Wait for momentum and rubber-banding to finish before prepending rows.
                if !visibleRows.userScrolling && visibleRows.reachedTop {
                    visibleRows.reachedTop = false
                    if phase == .idle && model.canPageHistory && !model.showingSearch {
                        earlierRequest = UUID()
                    }
                }
            }
            .onScrollGeometryChange(for: TranscriptLayout?.self) { [trackingViewport] geometry in
                trackingViewport ? TranscriptLayout(geometry) : nil
            } action: { old, current in
                guard let layout = current, !model.showingSearch else { return }
                // Text wraps in multiple layout passes. An intermediate offset reset
                // during a width change is not a request to stop following replies.
                if let old, old.viewportWidth != layout.viewportWidth, model.isNearBottom,
                   !visibleRows.userScrolling { followingWidth = layout.viewportWidth }
                if !layout.nearTop || layout.atBottom { visibleRows.reachedTop = false }
                else if old?.nearTop == false && visibleRows.userScrolling && model.canPageHistory {
                    visibleRows.reachedTop = true
                }
                let resized = old?.contentHeight != layout.contentHeight || old?.viewportHeight != layout.viewportHeight
                if layout.atBottom {
                    if !model.isNearBottom { model.isNearBottom = true }
                    if model.hasNewMessages { model.markReadIfVisible() }
                } else if visibleRows.userScrolling || (!resized && followingWidth == nil) || (old == nil && model.messageJump != nil) {
                    // Also respect keyboard navigation and jumps to an earlier message.
                    model.isNearBottom = false
                } else if model.isNearBottom && followingWidth == nil && !model.isLoadingOlder {
                    // A lazy stack may refine its estimated height after a jump.
                    scrollToBottom(proxy)
                }
            }
            .task(id: followingWidth) {
                guard followingWidth != nil else { return }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                followingWidth = nil
                if model.isNearBottom && !model.showingSearch { scrollToBottom(proxy) }
            }
            .task(id: earlierRequest) {
                guard let request = earlierRequest else { return }
                defer { if earlierRequest == request { earlierRequest = nil } }
                guard !model.showingSearch, !model.isNearBottom else { return }
                await loadOlder(automatic: true)
            }
            .onChange(of: messages.first?.id) { _, _ in
                // Scroll only once the new IDs are in the lazy stack. Using the proxy
                // immediately after the fetch would still target the previous layout.
                guard let anchor = visibleRows.pendingAnchor else { return }
                visibleRows.pendingAnchor = nil
                if !model.showingSearch && !model.isNearBottom { proxy.scrollTo(anchor, anchor: .top) }
            }
            .onChange(of: model.scrollToLatestRequest) { _, _ in
                if !model.showingSearch {
                    highlightedMessageID = nil
                    scrollToBottom(proxy)
                }
            }
            .onChange(of: model.messageJump, initial: true) { _, jump in
                guard let jump else { return }
                followingWidth = nil
                highlightedMessageID = jump.id
                proxy.scrollTo(jump.id, anchor: .center)
            }
            .task {
                // Initial layout estimates several sizes before the lazy rows and
                // composer have been measured. Ignore those transient offsets.
                await Task.yield()
                guard !Task.isCancelled else { return }
                trackingViewport = true
            }
            .onDisappear {
                trackingViewport = false
                visibleRows.reachedTop = false
                visibleRows.pendingAnchor = nil
            }
            .onChange(of: model.showingSearch) { _, shown in
                if shown {
                    followingWidth = nil
                    beforeSearchAnchorID = model.messages.first { visibleRows.ids.contains($0.id) }?.id
                    searchStartedAtBottom = model.isNearBottom
                } else if model.searchShouldRestorePosition {
                    if searchStartedAtBottom { scrollToBottom(proxy) }
                    else if let id = beforeSearchAnchorID { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .task(id: model.messageJump) {
                guard let jump = model.messageJump else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled, highlightedMessageID == jump.id { highlightedMessageID = nil }
            }
            .onChange(of: model.findScrollRequest) { _, _ in scrollToSearchResult(proxy) }
            .onChange(of: model.activeSearchResultID) { _, _ in scrollToSearchResult(proxy) }
            .overlay(alignment: .bottom) {
                if (!model.isNearBottom || model.hasNewMessages) && !model.showingSearch {
                    Button {
                        if let unread = model.firstUnreadID, model.hasNewMessages {
                            model.jumpToMessage(unread)
                        } else { model.jumpToLatest() }
                    } label: {
                        Label(model.hasNewMessages ? "New messages" : "Latest", systemImage: "arrow.down").font(.callout.weight(.medium))
                    }
                    .chatGlassButton().buttonBorderShape(.capsule).controlSize(.large)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func scrollToSearchResult(_ proxy: ScrollViewProxy) {
        guard model.showingSearch, let id = model.activeSearchResultID else { return }
        if reduceMotion { proxy.scrollTo(id, anchor: .center) }
        else { withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) } }
    }

    private func loadOlder(automatic: Bool = false) async {
        guard model.canPageHistory else { return }
        let first = automatic ? model.messages.first?.id : model.messages.first { visibleRows.ids.contains($0.id) }?.id
        let previous = model.messages.first?.id
        guard await model.loadOlder(), !Task.isCancelled, !model.showingSearch,
              !model.access.locked, model.messages.first?.id != previous,
              let first, visibleRows.ids.contains(first) else { return }
        visibleRows.pendingAnchor = first
    }
    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        // An animated target goes stale if another reply arrives during the jump.
        proxy.scrollTo("conversation-bottom", anchor: .bottom)
    }

    private var connectionView: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(nsImage: DotChatIcon.image ?? NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width: 96, height: 96)
                .accessibilityHidden(true)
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
                        }.chatGlassButton(prominent: true).controlSize(.large)
                            .accessibilityIdentifier("signInWithChatGPT")
                    }
                    Button("Reconnect") { Task { await model.connect() } }
                        .chatGlassButton().controlSize(.large).accessibilityIdentifier("reconnect")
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
                    Text(model.connectionLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        .help(model.lastSynced.map { "Last synced " + $0.formatted(date: .abbreviated, time: .shortened) }
                            ?? "Conversation has not synced yet")
                }.frame(maxWidth: 160, alignment: .leading)
            }.padding(.horizontal, 6).frame(maxWidth: 210)
                .accessibilityElement(children: .combine)
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if let user = model.session?.user {
                    Text(user.name)
                    Divider()
                }
                Button("Open in Browser", systemImage: "arrow.up.right.square") { model.openChatGPT() }
                SettingsLink { Label("Settings…", systemImage: "gearshape") }
                Button("Reconnect", systemImage: "arrow.clockwise") { Task { await model.connect() } }
                    .disabled(model.isSending || model.isConnecting)
                if model.session != nil {
                    Divider()
                    Button("Disconnect dotChat", systemImage: "rectangle.portrait.and.arrow.right") {
                        Task { await model.disconnect() }
                    }
                }
            } label: {
                Group {
                    if let user = model.session?.user {
                        AvatarView(name: user.name, url: user.avatarURL, size: 26)
                    } else {
                        Image(systemName: "person.crop.circle").font(.system(size: 16))
                    }
                }.frame(width: 32, height: 32)
            }
            // Use the avatar as the entire button face, including while the menu tracks.
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Account and settings").accessibilityLabel("Account and settings")
            .accessibilityIdentifier("accountMenu")
        }.sharedBackgroundVisibility(.hidden).visibilityPriority(.high)
    }
}

struct MessageRow: View {
    @Environment(\.chatBodyFontSize) private var fontSize
    @Environment(\.colorScheme) private var colorScheme
    let message: Message
    let isSearchResult: Bool
    let startsGroup: Bool
    @Bindable var model: ChatViewModel
    private var isUser: Bool { message.role == .user }
    private var isSystem: Bool { message.role == .system }
    @Environment(\.findPhrase) private var query
    @Environment(\.colorSchemeContrast) private var contrast
    var inThread = false
    @State var hovering = false
    @State private var activeAction: String?
    private var saved: Bool { model.isSaved(message.id) }
    private var hasReactions: Bool { !message.reactionSummaries.isEmpty }
    private var senderName: String {
        model.senderName(for: message.role)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isUser { Spacer(minLength: 72) }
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
                        Text(message.createdAt, format: .dateTime.hour().minute()).foregroundStyle(.secondary)
                    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 3)
                }
                if let target = message.reply, !inThread {
                    ReplyLink(target: target, model: model)
                }
                VStack(alignment: .leading, spacing: 10) {
                    if !message.text.isEmpty {
                        Group {
                            if isUser { FindText(message.text).textSelection(.enabled) }
                            else { MarkdownMessageView(source: message.text).environment(\.codeFileModel, model) }
                        }.lineSpacing(3)
                         .environment(\.findPhrase, model.searchAttachmentsOnly ? "" : query)
                    }
                    ForEach(message.attachments) { attachment in
                        AttachmentCard(attachment: attachment, model: model)
                    }
                }
                .font(.system(size: fontSize))
                .padding(.horizontal, 15).padding(.vertical, 12)
                .background(isUser ? Color.accentColor.opacity(0.105) : ChatPalette.reply(colorScheme), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    if isSearchResult {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color.accentColor, lineWidth: 2)
                    }
                }
                .overlay(alignment: isUser ? .topLeading : .topTrailing) {
                    if hasReactions {
                        // Only the inner edge overlaps the bubble, even with multiple badges.
                        // A group header leaves five points above short replies like “OK”.
                        MessageReactionsView(message: message, userID: model.session?.user.id,
                            userName: model.session?.user.name ?? "You", dotName: model.session?.dot.displayName ?? "Your Dot")
                            .fixedSize()
                            .visualEffect { [isUser, startsGroup] badge, geometry in
                                badge.offset(x: (isUser ? -1 : 1) * (geometry.size.width - 11),
                                             y: startsGroup ? -5 : -geometry.size.height / 2)
                            }
                    }
                }
                .overlay(alignment: isUser ? .bottomTrailing : .bottomLeading) {
                    if saved {
                        Image(systemName: "bookmark.fill").font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .offset(x: isUser ? 13 : -13, y: -7)
                            .accessibilityLabel("Saved message")
                    }
                }
                .modifier(SwipeToReply(messageID: message.id, enabled: message.delivery == .sent) {
                    model.startReply(message)
                })
                .frame(maxWidth: 610, alignment: isUser ? .trailing : .leading)
                .contextMenu {
                    if message.delivery == .sent {
                        Button("Reply", systemImage: "arrowshape.turn.up.left") { model.startReply(message) }
                        Button(saved ? "Remove Bookmark" : "Save Message", systemImage: saved ? "bookmark.slash" : "bookmark") {
                            model.toggleSaved(message)
                        }
                    }
                    if !message.text.isEmpty {
                        Button("Copy message", systemImage: "doc.on.doc", action: copyMessage)
                    }
                }
                if !inThread, !model.replies(to: message.id).isEmpty {
                    let count = model.replies(to: message.id).count
                    Button { model.presentedThread = message } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrowshape.turn.up.left")
                            Text(count == 1 ? "1 reply" : "\(count) replies")
                            Image(systemName: "chevron.right").imageScale(.small)
                        }
                        .font(.caption).padding(.horizontal, 4).frame(minHeight: 18)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .help("Show original and replies")
                }
                if isUser, message.delivery != .sent { deliveryLabel }
            }
            if !isUser { Spacer(minLength: 65) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .contentShape(Rectangle())
        .overlay(alignment: isUser ? .bottomLeading : .bottomTrailing) {
            if hovering { actions }
        }
        .onHover { inside in
            hovering = inside
            if !inside { activeAction = nil }
        }
        .accessibilityElement(children: .contain)
    }

    private func copyMessage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.text, forType: .string)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            if !message.text.isEmpty {
                action("Copy message", "doc.on.doc", copyMessage)
            }
            if message.delivery == .sent {
                action("Reply", "arrowshape.turn.up.left") { model.startReply(message) }
                action(saved ? "Remove Bookmark" : "Save Message", saved ? "bookmark.fill" : "bookmark") {
                    model.toggleSaved(message)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func action(_ label: String, _ symbol: String, _ handler: @escaping () -> Void) -> some View {
        Button(action: handler) {
            Image(systemName: symbol)
                .font(.system(size: 9))
                .foregroundStyle(.primary.opacity(activeAction == symbol || contrast == .increased ? 1 : 0.44))
                // Quiet glyphs, with the original pointer targets and row geometry.
                .frame(width: 23, height: 22)
                .contentShape(Rectangle())
        }
        .onHover { inside in
            if inside { activeAction = symbol }
            else if activeAction == symbol { activeAction = nil }
        }
        .help(label).accessibilityLabel(label)
    }

    private var deliveryLabel: some View {
        HStack(spacing: 6) {
            switch message.delivery {
            case .sending:
                if let requestID = message.requestID,
                   let pending = model.snapshot?.pendingSends.first(where: { $0.id == requestID }),
                   let file = pending.attachments.first(where: { $0.uploaded == nil }),
                   let progress = model.uploadProgress[file.id] {
                    ProgressView(value: min(max(progress, 0), 1)).frame(width: 55)
                    Text(file.name).lineLimit(1)
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                } else { Text("Sending…") }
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
                        .disabled(model.isSending || !model.draft.isEmpty || !model.draftAttachments.isEmpty || model.replyTarget != nil)
                    Button("Dismiss") { model.dismissFailed(request) }.buttonStyle(.plain)
                        .disabled(model.isSending)
                }
            }
        }.font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 3)
    }
}

enum AttachmentIcon: Equatable {
    case pdf, image, video, text, file, external

    init(_ attachment: AttachmentReference) {
        switch attachment.kind {
        case .thread, .unsupported: self = .external
        case .image: self = .image
        case .file:
            let mime = attachment.mimeType?.components(separatedBy: ";").first?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let ext = (attachment.name as NSString).pathExtension.lowercased()
            if mime.hasPrefix("image/") { self = .image }
            else if mime.hasPrefix("video/") { self = .video }
            else if mime.hasPrefix("text/") { self = .text }
            else {
                self = Self.classify(UTType(mimeType: mime))
                    ?? Self.classify(UTType(filenameExtension: ext)) ?? .file
            }
        }
    }

    private static func classify(_ type: UTType?) -> Self? {
        guard let type else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .text) || type.conforms(to: .rtfd)
            || ["doc", "docx", "odt", "pages"].contains(type.preferredFilenameExtension ?? "") { return .text }
        return nil
    }

    @ViewBuilder var glyph: some View {
        switch self {
        case .pdf:
            Text(verbatim: "PDF").font(.system(size: 9, weight: .bold, design: .rounded))
                .frame(width: 25, height: 17)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 1.4))
        case .image: Image(systemName: "photo")
        case .video: Image(systemName: "film")
        case .text: Image(systemName: "doc.text")
        case .file: Image(systemName: "doc")
        case .external: Image(systemName: "arrow.up.right.square")
        }
    }
}

struct AttachmentCard: View {
    let attachment: AttachmentReference
    @State private var thumbnail: NSImage?
    @State private var sample: CodeSample?
    private var isCode: Bool {
        canDownload && attachment.kind == .file && AttachmentPolicy.isDeveloperFile(attachment.name)
    }
    @Bindable var model: ChatViewModel
    private var external: Bool { attachment.kind == .thread || attachment.kind == .unsupported }
    private var canDownload: Bool { !external && attachment.fileID != nil }

    var body: some View {
        Group {
            if canDownload {
                label.accessibilityHidden(true)
                    .overlay { AttachmentDragButton(attachment: attachment, model: model) }
            } else if external {
                Button { Task { await model.preview(attachment) } } label: { label }
                    .buttonStyle(.plain)
                    .help("Open " + attachment.name)
            } else {
                label
            }
        }
        .task(id: attachment.fileID ?? attachment.id) {
            thumbnail = nil
            sample = nil
            guard canDownload else { return }
            if isCode {
                let result = await model.loadCodeSample(attachment)
                if !Task.isCancelled { sample = result }
                return
            }
            let data = await model.loadThumbnail(attachment)
            guard !Task.isCancelled, let data else { return }
            thumbnail = NSImage(data: data)
        }
    }

    @ViewBuilder private var label: some View {
        if isCode {
            CodePreview(name: attachment.name, byteCount: attachment.byteCount, sample: sample,
                        opening: model.previewingAttachmentID == attachment.id)
        } else {
            standardLabel
        }
    }

    private var standardLabel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image = thumbnail {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 9) {
                AttachmentIcon(attachment).glyph
                    .font(.system(size: 18)).symbolRenderingMode(.monochrome)
                    .foregroundStyle(.secondary).frame(width: 26, height: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    FindText(attachment.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Text(external ? "Review in ChatGPT" : canDownload ? attachment.mimeType ?? "Attachment" : "Preview unavailable")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                if model.previewingAttachmentID == attachment.id {
                    ProgressView().controlSize(.small).accessibilityLabel("Opening preview")
                } else if external || canDownload {
                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(10).background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.06)))
    }
}

struct ChatWindowConfiguration: NSViewRepresentable {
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
        window.identifier = NSUserInterfaceItemIdentifier("dotChatMainWindow")
        if savesFrame {
            window.setFrameAutosaveName("dotChatMainWindow")
        }
    }
}
