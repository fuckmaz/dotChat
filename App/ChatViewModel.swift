import AppKit
import QuickLookUI
import Foundation
import Observation
import UniformTypeIdentifiers
import UserNotifications
import DotChatCore

@MainActor
@Observable
final class ChatViewModel {
    var snapshot: ConversationSnapshot? {
        didSet {
            if oldValue?.session.conversationKey != snapshot?.session.conversationKey {
                invalidateFileAccess()
                prompts.selectConversation(snapshot?.session.conversationKey.storageKey)
                showingPrompts = false
            }
            visibleCache = nil
            replyCache = nil
            resultCache = nil
            if let unread = firstUnreadID, snapshot?.messages.contains(where: { $0.id == unread && $0.deletedAt == nil }) != true {
                markRead()
            }
        }
    }
    @ObservationIgnored private var replyCache: [String: [Message]]?
    @ObservationIgnored private var visibleCache: [Message]?
    @ObservationIgnored private var resultCache: [String]?
    @ObservationIgnored private var historyEpoch = UUID()
    var historyRange: MessageHistoryRange {
        didSet {
            guard oldValue != historyRange else { return }
            if !isDemo { defaults.set(historyRange.rawValue, forKey: MessageHistoryRange.preferenceKey) }
            earlierSearchTask?.cancel()
            updateHistoryCutoff()
        }
    }
    private(set) var historyCutoff: Date?

    func updateHistoryCutoff(now: Date = .now) {
        let next = historyRange.cutoff(relativeTo: now)
        guard next != historyCutoff else { return }
        let previous = historyCutoff
        historyCutoff = next
        // Let the range roll forward without resetting an active search every minute.
        if let previous, let next, next > previous,
           !(snapshot?.messages.contains { $0.createdAt >= previous && $0.createdAt < next } ?? false) { return }
        visibleCache = nil
        replyCache = nil
        resetSearchSelection()
        if let parent = presentedThread, !messages.contains(where: { $0.id == parent.id }) { presentedThread = nil }
        if let unread = firstUnreadID, !messages.contains(where: { $0.id == unread }) { markRead() }
    }

    private var oldestLoadedDate: Date? {
        snapshot?.contiguousHistoryStart ?? snapshot?.messages.first?.createdAt
    }
    var reachedHistoryLimit: Bool {
        guard let historyCutoff, let oldestLoadedDate else { return false }
        return oldestLoadedDate < historyCutoff
    }
    var hasEarlierHistory: Bool { snapshot?.olderCursor != nil && !reachedHistoryLimit }

    var status: ConnectionStatus = .disconnected
    var draft = ""
    var draftAttachments: [PendingAttachment] = []
    var notice: String?
    var isConnecting = false
    var isSigningIn = false
    var isSending = false
    var isLoadingOlder = false
    var isWorking = false
    var inlineActivity: DotActivity?
    var searchText = "" {
        didSet {
            guard oldValue != searchText else { return }
            resetSearchSelection()
        }
    }
    var selectedSearchResultID: String?
    var findScrollRequest = UUID()
    @ObservationIgnored weak var searchField: NSTextField?
    var searchFocusRequest = UUID()
    private(set) var searchShouldRestorePosition = true
    var showingSearch = false
    var searchAttachmentsOnly = false { didSet { resetSearchSelection() } }
    var searchDate: Date? { didSet { resetSearchSelection() } }
    var earlierSearchTask: Task<Void, Never>?
    var earlierSearchStatus: String?
    var libraryTab: ConversationLibrary.Tab?
    var savedIDs: Set<String> { Set(snapshot?.bookmarks?.keys.map { $0 } ?? []).union(legacySavedIDs) }
    private var legacySavedIDs: Set<String> = []
    var savedMessages: [Message] {
        (snapshot?.bookmarks?.values.map { $0 } ?? []).sorted { $0.createdAt > $1.createdAt }
    }
    private(set) var firstUnreadID: String?
    private(set) var lastSynced: Date?
    var messageJump: MessageJump?
    var presentedThread: Message?
    var replyTarget: ReplyReference? { snapshot?.draftReply }
    private(set) var previewingAttachmentID: String?
    @ObservationIgnored private var downloadTasks: [String: Task<URL, Error>] = [:]
    @ObservationIgnored private var downloadedFiles: [String: URL] = [:]
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var disconnecting = false

    var uploadProgress: [UUID: Double] = [:]
    @ObservationIgnored private let thumbnails: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    var previewURL: URL?
    var focusRequest = UUID()
    var scrollToLatestRequest = UUID()
    var isNearBottom = true
    var hasNewMessages = false
    var codexPath: String
    let isDemo: Bool
    let access: ConversationLock
    let prompts: PromptLibrary
    var showingPrompts = false
    var showSendHint = true

    @ObservationIgnored private var service: any DotService
    @ObservationIgnored private var cache: ConversationCache?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var deliveryTask: Task<Void, Never>?
    @ObservationIgnored private var fullSaveNeeded = true
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshRequested = false
    @ObservationIgnored private var changedMessageIDs: Set<String> = []
    @ObservationIgnored private(set) var generation = UUID()
    @ObservationIgnored private var started = false
    @ObservationIgnored private let demoStagingRoot: URL?
    @ObservationIgnored private let defaults: UserDefaults

    init(service: (any DotService)? = nil, isDemo: Bool = false, cache: ConversationCache? = nil,
         defaults: UserDefaults = .standard, access: ConversationLock? = nil) {
        let storedRange = defaults.string(forKey: MessageHistoryRange.preferenceKey)
        let range = isDemo ? .forever : storedRange.flatMap(MessageHistoryRange.init(rawValue:)) ?? .forever
        self.historyRange = range
        self.historyCutoff = range.cutoff(relativeTo: .now)
        self.isDemo = isDemo
        prompts = PromptLibrary(defaults: isDemo ? nil : defaults)
        self.access = access ?? ConversationLock(defaults: defaults, demo: isDemo)
        self.defaults = defaults
        demoStagingRoot = isDemo ? FileManager.default.temporaryDirectory.appendingPathComponent("dotChat-demo-\(UUID().uuidString)/Staged", isDirectory: true) : nil
        let savedPath = defaults.string(forKey: "codexPath") ?? ""
        codexPath = savedPath
        self.service = service ?? (isDemo ? MockDotService() : LiveDotService(codexPath: savedPath.isEmpty ? nil : savedPath))
        do { self.cache = try cache ?? ConversationCache.make(inMemory: isDemo) }
        catch { notice = "Local storage could not be opened. \(error.localizedDescription)" }
    }

    var session: DotSession? { snapshot?.session }
    var activity: DotActivity? {
        guard status == .connected, session != nil else { return nil }
        return inlineActivity ?? (isWorking ? DotActivity(kind: .working) : nil)
    }
    var messages: [Message] {
        guard let snapshot else { return [] }
        let start = max(historyCutoff ?? .distantPast, snapshot.contiguousHistoryStart ?? .distantPast)
        if let visibleCache { return visibleCache }
        let visible = MessageReconciler.visibleMessages(in: snapshot, since: start)
        visibleCache = visible
        return visible
    }
    var searchResultIDs: [String] {
        guard showingSearch else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasSearchCriteria else { return [] }
        // Re-register the observed inputs even on a cache hit.
        _ = snapshot
        _ = historyCutoff
        _ = searchDate
        _ = searchAttachmentsOnly
        if let resultCache { return resultCache }
        let matches = messages.filter { message in
            if let searchDate, !Calendar.current.isDate(message.createdAt, inSameDayAs: searchDate) { return false }
            if searchAttachmentsOnly && message.attachments.isEmpty { return false }
            return query.isEmpty || (!searchAttachmentsOnly && message.text.localizedStandardContains(query))
                || message.attachments.contains { $0.name.localizedStandardContains(query) }
        }.map(\.id)
        resultCache = matches
        return matches
    }
    var hasSearchCriteria: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || searchDate != nil || searchAttachmentsOnly
    }

    private func resetSearchSelection() {
        resultCache = nil
        earlierSearchStatus = nil
        selectedSearchResultID = searchResultIDs.last
        findScrollRequest = UUID()
    }

    func searchEarlierHistory() {
        guard showingSearch, hasSearchCriteria, earlierSearchTask == nil, !isLoadingOlder,
              status == .connected, hasEarlierHistory else { return }
        let token = generation
        earlierSearchTask = Task { [weak self] in
            guard let self else { return }
            var pages = 0
            while pages < 5, !Task.isCancelled, self.generation == token,
                  self.status == .connected, self.hasEarlierHistory, let cursor = self.snapshot?.olderCursor {
                await self.loadOlder()
                guard self.generation == token, !Task.isCancelled else { break }
                if self.snapshot?.olderCursor == cursor { break }
                pages += 1
            }
            guard self.generation == token else { return }
            self.earlierSearchTask = nil
            if !Task.isCancelled {
                if self.reachedHistoryLimit {
                    self.earlierSearchStatus = "Reached history limit"
                } else if self.snapshot?.olderCursor == nil {
                    self.earlierSearchStatus = "Reached the start of the conversation"
                } else {
                    self.earlierSearchStatus = "Searched \(pages) more history pages"
                }
            }
        }
    }

    func jumpToMessage(_ id: String) {
        guard messages.contains(where: { $0.id == id }) else { return }
        if firstUnreadID == id { markRead() }
        presentedThread = nil
        libraryTab = nil
        if showingSearch { closeSearch(restorePosition: false) }
        messageJump = MessageJump(id: id)
    }

    private var savedKey: String? { session.map { "savedMessages." + $0.conversationKey.storageKey } }

    private func restoreBookmarks() {
        legacySavedIDs = isDemo ? [] : Set(savedKey.flatMap { defaults.stringArray(forKey: $0) } ?? [])
        if let saved = snapshot?.bookmarks { legacySavedIDs.subtract(saved.keys) }
        migrateBookmarks()
    }

    private func migrateBookmarks() {
        guard !legacySavedIDs.isEmpty, var current = snapshot else { return }
        var saved = current.bookmarks ?? [:]
        for message in current.messages where legacySavedIDs.contains(message.id) {
            if message.deletedAt == nil { saved[message.id] = message }
            legacySavedIDs.remove(message.id)
        }
        current.bookmarks = saved
        snapshot = current
    }

    func isSaved(_ id: String) -> Bool {
        snapshot?.bookmarks?[id] != nil || legacySavedIDs.contains(id)
    }

    var canPageHistory: Bool {
        status == .connected && !access.locked && !isConnecting && !isLoadingOlder
            && earlierSearchTask == nil && hasEarlierHistory
    }

    func toggleSaved(_ message: Message) {
        guard message.delivery == .sent, let savedKey, var current = snapshot else { return }
        var saved = current.bookmarks ?? [:]
        if saved.removeValue(forKey: message.id) == nil { saved[message.id] = message }
        current.bookmarks = saved
        snapshot = current
        legacySavedIDs.remove(message.id)
        if !isDemo { defaults.set(savedIDs.sorted(), forKey: savedKey) }
        scheduleSave()
    }

    func lockConversation() {
        guard access.enabled else { return }
        access.lock()
        invalidateFileAccess()
        if QLPreviewPanel.sharedPreviewPanelExists() { QLPreviewPanel.shared()?.orderOut(nil) }
        showingPrompts = false
        presentedThread = nil
        libraryTab = nil
        previewingAttachmentID = nil
        previewURL = nil
        if showingSearch { closeSearch(restorePosition: false) }
    }

    func markRead() {
        firstUnreadID = nil
        hasNewMessages = false
    }

    private var readingChat: Bool {
        NSApp.isActive && NSApp.keyWindow?.identifier?.rawValue == "dotChatMainWindow"
            && !access.locked && isNearBottom && !showingSearch && libraryTab == nil && presentedThread == nil
    }

    func markReadIfVisible() {
        if readingChat { markRead() }
    }

    func replies(to parentID: String) -> [Message] {
        let visible = messages
        if replyCache == nil {
            var grouped: [String: [Message]] = [:]
            for message in visible {
                if let reply = message.reply { grouped[reply.parentID, default: []].append(message) }
            }
            replyCache = grouped
        }
        return replyCache?[parentID] ?? []
    }

    func senderName(for role: MessageRole) -> String {
        switch role {
        case .assistant: session?.dot.displayName ?? "Dot"
        case .system: "System"
        case .user: session?.user.name ?? "You"
        }
    }

    func startReply(_ message: Message) {
        guard !access.locked, let current = messages.first(where: { $0.id == message.id }),
              let target = ReplyReference(parent: current) else { return }
        presentedThread = nil
        snapshot?.draftReply = target
        draftChanged()
        focusComposer()
    }

    func cancelReply() {
        snapshot?.draftReply = nil
        draftChanged()
        focusComposer()
    }

    func jumpToOriginal(_ target: ReplyReference) {
        guard messages.contains(where: { $0.id == target.parentID }) else {
            notice = "The original message is outside the current history or was deleted."
            return
        }
        jumpToMessage(target.parentID)
    }

    func dismissFailed(_ id: UUID) {
        guard !isSending, let pending = snapshot?.pendingSends.first(where: { $0.id == id }),
              pending.delivery == .failed else { return }
        snapshot?.pendingSends.removeAll { $0.id == id }
        cleanStagedFiles(pending.attachments)
        scheduleSave()
    }

    private func recordIncoming(_ message: Message, notify: Bool) {
        guard message.role == .assistant, message.deletedAt == nil,
              message.createdAt >= (historyCutoff ?? .distantPast) else { return }
        if !readingChat {
            if firstUnreadID == nil { firstUnreadID = message.id }
            hasNewMessages = true
        }
        guard notify, !isDemo, !NSApp.isActive,
              defaults.bool(forKey: "replyNotifications"), let key = session?.conversationKey else { return }
        let content = UNMutableNotificationContent()
        content.title = access.enabled ? "New dotChat reply" : "New reply from " + (session?.dot.displayName ?? "Dot")
        content.body = !access.enabled && defaults.bool(forKey: "replyNotificationPreviews") && !message.text.isEmpty
            ? String(message.text.prefix(160)) : "Open dotChat to read the reply."
        content.userInfo = ["messageID": message.id, "conversationKey": key.storageKey]
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: key.storageKey + "." + message.id, content: content, trigger: nil)
        )
    }

    /// Catch up through the previous checkpoint or save a resumable cursor at
    /// the history limit. A websocket event alone cannot establish continuity.
    private func syncHistory(markUnread: Bool) async throws {
        guard let key = session?.conversationKey else { return }
        let token = generation, epoch = historyEpoch
        let checkpoint = snapshot?.syncedThroughID ?? snapshot?.messages.last?.id
        let anchor = snapshot?.messages.last { $0.id == checkpoint }
        var cursor: String?
        var visited = Set<String>()
        var incoming: [Message] = []
        var gapStart: Date?
        repeat {
            try Task.checkCancellation()
            let page = try await service.history(before: cursor)
            guard isCurrent(token, key: key), historyEpoch == epoch else { throw CancellationError() }
            try Task.checkCancellation()
            incoming.append(contentsOf: page.messages)
            cursor = page.olderCursor
            guard let anchor, let next = cursor,
                  !page.messages.contains(where: { $0.id == anchor.id || $0.createdAt < anchor.createdAt })
            else { break }
            if let historyCutoff, let oldest = page.messages.map(\.createdAt).min(), oldest < historyCutoff {
                gapStart = oldest
                break
            }
            guard visited.insert(next).inserted else { throw DotChatError.unexpectedResponse }
        } while true

        guard var current = snapshot else { return }
        // An unchanged refresh should not rebuild and rewrite a long transcript.
        let newestID = incoming.max { $0.createdAt < $1.createdAt }?.id
        if let newestID, current.syncedThroughID == newestID,
           current.pendingSends.isEmpty,
           current.messages.suffix(incoming.count).elementsEqual(incoming, by: { cached, raw in
               cached == raw.restoringReply(cached.reply)
           }) {
            lastSynced = .now
            return
        }
        let known = Set(current.messages.map(\.id))
        if anchor == nil || gapStart != nil {
            current.olderCursor = cursor
            current.contiguousHistoryStart = gapStart
        }
        current.syncedThroughID = newestID ?? checkpoint
        apply(incoming, to: &current)
        snapshot = current
        migrateBookmarks()
        scheduleSave()
        lastSynced = .now
        if markUnread, let anchor, !readingChat {
            let recent = current.messages.reversed().prefix(while: { $0.createdAt >= anchor.createdAt }).reversed()
            if let earliest = recent.first(where: {
                $0.createdAt >= (historyCutoff ?? .distantPast) && $0.role == .assistant
                    && $0.deletedAt == nil && !known.contains($0.id)
            }) {
                if let firstUnreadID, let first = current.messages.first(where: { $0.id == firstUnreadID }),
                   earliest.createdAt < first.createdAt { self.firstUnreadID = earliest.id }
                recordIncoming(earliest, notify: false)
            }
        }
    }

    private func apply(_ messages: [Message], to current: inout ConversationSnapshot) {
        let pending = current.pendingSends
        MessageReconciler.apply(messages, to: &current)
        if !isDemo, messages.contains(where: { $0.deletedAt != nil }), let savedKey {
            legacySavedIDs.subtract(messages.filter { $0.deletedAt != nil }.map(\.id))
            defaults.set(legacySavedIDs.union(current.bookmarks?.keys.map { $0 } ?? []).sorted(), forKey: savedKey)
        }
        // A late acknowledgement can arrive via history or a live event
        // after the sending task has already finished.
        for send in pending where !current.pendingSends.contains(where: { $0.id == send.id }) {
            cleanStagedFiles(send.attachments)
        }
    }

    var activeSearchResultID: String? {
        let results = searchResultIDs
        return selectedSearchResultID.flatMap { results.contains($0) ? $0 : nil } ?? results.last
    }
    var searchResultLabel: String {
        let results = searchResultIDs
        guard let id = activeSearchResultID, let index = results.firstIndex(of: id) else { return "No matches" }
        return "\(index + 1) of \(results.count)"
    }
    func focusComposer() {
        if showingSearch { closeSearch() }
        else { focusRequest = UUID() }
    }
    func openSearch() {
        searchShouldRestorePosition = true
        showingSearch = true
        searchFocusRequest = UUID()
        if let field = searchField, let window = field.window, window.makeFirstResponder(field) {
            field.currentEditor()?.selectAll(nil)
        }
    }
    func closeSearch(restorePosition: Bool = true) {
        searchShouldRestorePosition = restorePosition
        showingSearch = false
        searchText = ""
        searchDate = nil
        searchAttachmentsOnly = false
        earlierSearchTask?.cancel()
        selectedSearchResultID = nil
        focusRequest = UUID()
    }
    func moveSearchResult(forward: Bool) {
        let results = searchResultIDs
        guard !results.isEmpty else { return }
        let current = activeSearchResultID.flatMap { results.firstIndex(of: $0) } ?? 0
        selectedSearchResultID = results[(current + (forward ? 1 : results.count - 1)) % results.count]
        findScrollRequest = UUID()
    }
    func jumpToLatest() {
        if showingSearch { closeSearch(restorePosition: false) }
        isNearBottom = true
        markRead()
        scrollToLatestRequest = UUID()
    }
    func refreshOrReconnect() async {
        guard !isConnecting, !isSending else { return }
        if status == .connected { await refresh() }
        else { await connect() }
    }
    var canSend: Bool {
        attachmentInputs.isEmpty && !access.locked && !showingSearch && status == .connected && !isConnecting && snapshot != nil && !isSending && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty)
    }
    var connectionLabel: String {
        status == .connected ? (isDemo ? "Preview conversation" : "Connected") : statusLabel
    }
    var statusLabel: String {
        switch status {
        case .connected: activity?.label(dotName: session?.dot.displayName ?? "Your Dot") ?? (isDemo ? "Preview conversation" : "Connected")
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case .authenticationRequired: "Sign-in needed"
        case .unavailable: "Dot unavailable"
        case .disconnected: "Disconnected"
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        await connect()
    }

    func connect() async {
        guard !disconnecting, !isConnecting, !isSending else { return }
        saveTask?.cancel(); saveTask = nil
        markInterruptedDeliveries()
        let oldSnapshot = snapshotForSaving()
        let token = UUID()
        generation = token
        resetSessionOperations()
        eventTask?.cancel()
        refreshTask?.cancel(); refreshTask = nil; refreshRequested = false; changedMessageIDs.removeAll()
        deliveryTask?.cancel()
        isSending = false
        isWorking = false; inlineActivity = nil
        isConnecting = true
        status = .connecting
        notice = nil
        defer {
            if generation == token {
                isConnecting = false
                if status == .connected { drainRefreshRequests() }
            }
        }
        if let oldSnapshot, let cache {
            do { try await cache.save(oldSnapshot) }
            catch { notice = "Couldn’t save the local conversation cache." }
        }
        guard generation == token else { return }
        let stream = await service.events()
        guard generation == token else { return }
        eventTask = Task { [weak self] in
            for await event in stream {
                guard let self, self.generation == token, !Task.isCancelled else { break }
                self.handle(event)
            }
        }
        do {
            try await restoreVerifiedOfflineCache(token: token)
            guard generation == token, !Task.isCancelled else { return }
            let session = try await service.connect()
            guard generation == token, !Task.isCancelled else { return }
            let previous = snapshot?.session.conversationKey
            let restored = previous == session.conversationKey ? nil : try await cache?.load(for: session.conversationKey)
            guard generation == token, !Task.isCancelled else { return }
            if previous != session.conversationKey {
                clearConversationExtras()
                snapshot = restored ?? ConversationSnapshot(session: session)
                draft = snapshot?.draft ?? ""
                draftAttachments = snapshot?.draftAttachments ?? []
                thumbnails.removeAllObjects()
                closeSearch(restorePosition: false)
                restoreBookmarks()
                firstUnreadID = nil
                lastSynced = nil
            }
            if snapshot?.session != session { snapshot?.session = session }
            try await syncHistory(markUnread: previous == session.conversationKey)
            guard generation == token, !Task.isCancelled else { return }
            if !isDemo, let encoded = try? JSONEncoder().encode(session.conversationKey) {
                defaults.set(encoded, forKey: "lastConversationKey")
            }
            status = .connected
            isSigningIn = false
            scheduleSave()
        } catch {
            guard generation == token else { return }
            handleConnectionError(error)
        }
    }

    private func restoreVerifiedOfflineCache(token: UUID) async throws {
        let identity = try await service.currentAccountIdentity()
        guard generation == token, !Task.isCancelled else { return }
        if let current = snapshot, let identity, current.session.account != identity {
            clearConversationExtras()
            closeSearch(restorePosition: false)
            snapshot = nil; draft = ""; draftAttachments = []
            thumbnails.removeAllObjects()
        }
        guard snapshot == nil, !isDemo, let cache,
              let data = defaults.data(forKey: "lastConversationKey"),
              let key = try? JSONDecoder().decode(ConversationKey.self, from: data),
              identity == key.account else { return }
        let restored = try await cache.load(for: key)
        guard generation == token, !Task.isCancelled else { return }
        snapshot = restored
        restoreBookmarks()
        draft = restored?.draft ?? ""
        draftAttachments = restored?.draftAttachments ?? []
    }

    func reconnectWithSavedPath() async {
        guard !isSending, !isConnecting, !disconnecting else { return }
        let trimmed = codexPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !FileManager.default.isExecutableFile(atPath: trimmed) {
            notice = "Choose an executable Codex CLI file."
            return
        }
        defaults.set(trimmed, forKey: "codexPath")
        await disconnect(clearView: false)
        service = isDemo ? MockDotService() : LiveDotService(codexPath: trimmed.isEmpty ? nil : trimmed)
        await connect()
    }

    func disconnect(clearView: Bool = true) async {
        guard !disconnecting else { return }
        disconnecting = true
        defer { disconnecting = false }
        saveTask?.cancel(); saveTask = nil
        markInterruptedDeliveries()
        let saved = snapshotForSaving()
        generation = UUID()
        resetSessionOperations()
        eventTask?.cancel(); eventTask = nil
        refreshTask?.cancel(); refreshTask = nil; refreshRequested = false; changedMessageIDs.removeAll()
        deliveryTask?.cancel(); deliveryTask = nil
        discardDownloads()
        status = .disconnected
        isConnecting = false; isSending = false; isWorking = false; inlineActivity = nil
        if clearView {
            clearConversationExtras()
            if let demoStagingRoot { try? FileManager.default.removeItem(at: demoStagingRoot.deletingLastPathComponent()) }
            closeSearch(restorePosition: false)
            snapshot = nil; draft = ""; draftAttachments = []
            thumbnails.removeAllObjects()
        }
        if let saved, let cache {
            do { try await cache.save(saved) }
            catch { notice = "Couldn’t save the local conversation cache." }
        }
        await service.disconnect()
    }

    func draftChanged() { scheduleSave(draftOnly: true) }

    func send() {
        guard canSend, snapshot != nil else { return }
        saveTask?.cancel(); saveTask = nil
        let pending = PendingSend(text: draft.trimmingCharacters(in: .whitespacesAndNewlines),
                                  attachments: draftAttachments, reply: replyTarget)
        snapshot?.draftReply = nil
        if draftAttachments.contains(where: { $0.localURL == previewURL }) { previewURL = nil }
        snapshot?.pendingSends.append(pending)
        draft = ""; draftAttachments = []
        focusRequest = UUID()
        if isNearBottom { markRead() }
        beginDelivery(id: pending.id, reconcileFirst: false)
    }

    func retry(_ requestID: UUID) {
        guard status == .connected, !isSending, !isConnecting,
              snapshot?.pendingSends.contains(where: { $0.id == requestID && $0.delivery != .sending }) == true else { return }
        beginDelivery(id: requestID, reconcileFirst: true)
    }

    func editFailed(_ requestID: UUID) {
        guard !isSending, draft.isEmpty, draftAttachments.isEmpty, replyTarget == nil,
              let pending = snapshot?.pendingSends.first(where: { $0.id == requestID }), pending.delivery == .failed else { return }
        saveTask?.cancel(); saveTask = nil
        presentedThread = nil
        draft = pending.text
        snapshot?.draftReply = pending.reply
        draftAttachments = pending.attachments
        snapshot?.pendingSends.removeAll { $0.id == requestID }
        focusComposer()
        scheduleSave()
    }

    func cancelDelivery() { deliveryTask?.cancel() }

    private func beginDelivery(id: UUID, reconcileFirst: Bool) {
        guard let key = snapshot?.session.conversationKey else { return }
        let token = generation
        isSending = true
        notice = nil
        deliveryTask = Task { [weak self] in
            guard let self else { return }
            let wasUncertain = self.snapshot?.pendingSends.first(where: { $0.id == id })?.delivery == .uncertain
            var submitted = false
            do {
                guard self.isCurrent(token, key: key) else { return }
                if reconcileFirst, let target = self.snapshot?.pendingSends.first(where: { $0.id == id }) {
                    var page = try await self.service.history(before: nil)
                    var visited: Set<String> = []
                    while true {
                        guard self.isCurrent(token, key: key) else { return }
                        try Task.checkCancellation()
                        if var current = self.snapshot {
                            self.apply(page.messages, to: &current)
                            self.snapshot = current
                        }
                        guard self.snapshot?.pendingSends.contains(where: { $0.id == id }) == true else { break }
                        let oldest = page.messages.map(\.createdAt).min()
                        guard target.delivery == .uncertain, let cursor = page.olderCursor,
                              oldest == nil || oldest! >= target.createdAt else { break }
                        guard visited.insert(cursor).inserted else { throw DotChatError.unexpectedResponse }
                        page = try await self.service.history(before: cursor)
                    }
                }
                guard var pending = self.snapshot?.pendingSends.first(where: { $0.id == id }) else {
                    self.isSending = false; self.deliveryTask = nil; self.scheduleSave(); return
                }
                try Task.checkCancellation()
                pending.delivery = .sending
                self.replacePending(pending)
                try await self.persistNow()
                for index in pending.attachments.indices where pending.attachments[index].uploaded == nil {
                    guard self.isCurrent(token, key: key) else { return }
                    try Task.checkCancellation()
                    let attachment = pending.attachments[index]
                    let uploaded = try await self.service.upload(file: attachment.localURL) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.isCurrent(token, key: key), self.isSending,
                                  self.snapshot?.pendingSends.contains(where: { $0.id == id }) == true else { return }
                            let previous = self.uploadProgress[attachment.id] ?? -1
                            if progress >= 1 || progress - previous >= 0.01 { self.uploadProgress[attachment.id] = progress }
                        }
                    }
                    guard self.isCurrent(token, key: key) else { return }
                    pending.attachments[index].uploaded = uploaded
                    self.replacePending(pending)
                    try await self.persistNow()
                }
                try Task.checkCancellation()
                guard self.isCurrent(token, key: key), self.snapshot?.pendingSends.contains(where: { $0.id == id }) == true else { throw CancellationError() }
                submitted = true
                let message = try await self.service.send(text: pending.wireText,
                    attachments: pending.attachments.compactMap(\.uploaded), requestID: pending.id)
                guard self.isCurrent(token, key: key) else { return }
                if var current = self.snapshot {
                    self.apply([message], to: &current)
                    self.snapshot = current
                }
            } catch {
                guard self.isCurrent(token, key: key) else { return }
                if var pending = self.snapshot?.pendingSends.first(where: { $0.id == id }) {
                    let definiteRejection: Bool
                    switch error as? DotChatError {
                    case .invalidAttachment, .rateLimited, .dotUnavailable, .notConnected,
                         .authenticationRequired, .accountChanged, .missingCodex, .incompatibleCodex: definiteRejection = true
                    default: definiteRejection = false
                    }
                    pending.delivery = wasUncertain || (submitted && !definiteRejection) || (error as? DotChatError) == .deliveryUncertain ? .uncertain : .failed
                    self.replacePending(pending)
                }
                if !(error is CancellationError) { self.notice = error.localizedDescription }
                if (error as? DotChatError) == .accountChanged || (error as? DotChatError) == .authenticationRequired {
                    self.persistBeforeAccountLoss()
                    self.invalidateAccount()
                }
            }
            guard self.isCurrent(token, key: key) else { return }
            self.isSending = false
            self.uploadProgress = [:]
            self.deliveryTask = nil
            self.scheduleSave()
        }
    }

    @discardableResult
    func loadOlder() async -> Bool {
        guard !access.locked, hasEarlierHistory, let cursor = snapshot?.olderCursor,
              !isLoadingOlder, let key = snapshot?.session.conversationKey else { return false }
        let token = generation, epoch = historyEpoch
        isLoadingOlder = true
        defer { if isCurrent(token, key: key) { isLoadingOlder = false } }
        do {
            let page = try await service.history(before: cursor)
            guard isCurrent(token, key: key), historyEpoch == epoch, !Task.isCancelled else { return false }
            guard hasEarlierHistory, var current = snapshot, current.olderCursor == cursor else { return false }
            apply(page.messages, to: &current)
            current.olderCursor = page.olderCursor == cursor ? nil : page.olderCursor
            if let start = current.contiguousHistoryStart {
                let oldest = page.messages.map(\.createdAt).min() ?? start
                current.contiguousHistoryStart = current.olderCursor == nil ? nil : min(start, oldest)
            }
            snapshot = current
            migrateBookmarks()
            scheduleSave()
            return true
        } catch {
            if isCurrent(token, key: key), !Task.isCancelled { notice = error.localizedDescription }
            return false
        }
    }

    func refresh() async {
        guard let key = session?.conversationKey, !refreshing, !isConnecting else { return }
        let token = generation, epoch = historyEpoch
        refreshing = true
        defer {
            if generation == token {
                refreshing = false
                drainRefreshRequests()
            }
        }
        do {
            let session = try await service.refreshProfile()
            guard isCurrent(token, key: key), epoch == historyEpoch else { return }
            guard session.conversationKey == key else { persistBeforeAccountLoss(); invalidateAccount(); return }
            if snapshot?.session != session { snapshot?.session = session; scheduleSave() }
            try await syncHistory(markUnread: true)
        } catch {
            if isCurrent(token, key: key), !Task.isCancelled, !(error is CancellationError) { handleRefreshError(error) }
        }
    }

    struct FileAccess: Equatable {
        let session: UUID
        let key: ConversationKey
        let revision: UUID
    }

    private var fileRevision = UUID()
    private var attachmentInputs: [UUID: FileAccess] = [:]
    var fileAccess: FileAccess? {
        guard !access.locked, let key = session?.conversationKey else { return nil }
        return FileAccess(session: generation, key: key, revision: fileRevision)
    }

    private func invalidateFileAccess() {
        fileRevision = UUID()
        attachmentInputs.removeAll()
    }

    // Reserve the draft synchronously, before any provider, panel or paste callback
    // can yield to Return. A stale completion only releases its own reservation.
    func beginAttachmentInput() -> UUID? {
        guard let origin = fileAccess else { return nil }
        let id = UUID()
        attachmentInputs[id] = origin
        return id
    }

    func chooseAttachments() {
        guard let input = beginAttachmentInput() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        panel.message = "Choose up to 10 images, documents or UTF-8 code files, 20 MiB each."
        panel.begin { [weak self] response in
            let urls = response == .OK ? panel.urls : []
            Task { @MainActor in await self?.finishAttachmentInput(input, files: urls) }
        }
    }

    func addAttachments(_ urls: [URL]) async {
        guard let input = beginAttachmentInput() else { return }
        await finishAttachmentInput(input, files: urls)
    }

    func finishAttachmentInput(_ input: UUID, files urls: [URL] = [], png: Data? = nil) async {
        defer { attachmentInputs[input] = nil }
        guard let origin = attachmentInputs[input], origin == fileAccess, !Task.isCancelled else { return }
        if let png { addPastedImage(png) }
        for url in urls {
            guard origin == fileAccess, !Task.isCancelled else { return }
            guard draftAttachments.count < AttachmentPolicy.maxCount else {
                notice = "You can attach up to 10 files per message."
                break
            }
            do {
                let id = UUID()
                let folder = try stagingDirectory(for: id)
                let file = try await Task.detached(priority: .userInitiated) {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let (bytes, name, _) = try AttachmentPolicy.read(url)
                        let destination = folder.appendingPathComponent(name)
                        try bytes.write(to: destination, options: .atomic)
                        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
                        return PendingAttachment(id: id, localURL: destination)
                    } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                }.value
                guard origin == fileAccess, !Task.isCancelled else {
                    cleanStagedFiles([file])
                    return
                }
                guard draftAttachments.count < AttachmentPolicy.maxCount else {
                    cleanStagedFiles([file])
                    notice = "You can attach up to 10 files per message."
                    break
                }
                draftAttachments.append(file)
                scheduleSave()
            } catch {
                if origin == fileAccess { notice = error.localizedDescription }
            }
        }
    }

    func addPastedImage(_ data: Data, isScreenshot: Bool = false) {
        guard fileAccess != nil else { return }
        guard !data.isEmpty, draftAttachments.count < AttachmentPolicy.maxCount, data.count <= AttachmentPolicy.maxBytes else {
            notice = "Choose up to 10 files, 20 MiB each."; return
        }
        do {
            let id = UUID()
            let url = try stagingDirectory(for: id).appendingPathComponent(isScreenshot ? "Screenshot.png" : "Pasted image.png")
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            draftAttachments.append(PendingAttachment(id: id, localURL: url))
            scheduleSave()
        } catch { notice = error.localizedDescription }
    }

    func removeAttachment(_ id: UUID) {
        let removed = draftAttachments.filter { $0.id == id }
        if removed.contains(where: { $0.localURL == previewURL }) { previewURL = nil }
        draftAttachments.removeAll { $0.id == id }
        cleanStagedFiles(removed)
        scheduleSave()
    }

    func previewDraft(_ id: UUID) {
        guard !access.locked, let file = draftAttachments.first(where: { $0.id == id }) else { return }
        guard FileManager.default.isReadableFile(atPath: file.localURL.path) else {
            notice = "This attachment is no longer available. Remove it and attach it again."
            return
        }
        previewingAttachmentID = nil
        previewURL = file.localURL
    }

    func preview(_ attachment: AttachmentReference) async {
        guard !access.locked else { return }
        let token = generation
        guard let key = snapshot?.session.conversationKey else { return }
        if attachment.kind == .thread || attachment.kind == .unsupported {
            if let url = attachment.destinationURL { openOfficial(url) } else { openChatGPT() }
            return
        }
        do {
            previewingAttachmentID = attachment.id
            defer { if isCurrent(token, key: key), previewingAttachmentID == attachment.id { previewingAttachmentID = nil } }
            let url = try await cachedDownload(attachment)
            guard isCurrent(token, key: key), previewingAttachmentID == attachment.id else { return }
            previewURL = url
        } catch { if isCurrent(token, key: key) { notice = error.localizedDescription } }
    }

    func saveAttachment(
        _ attachment: AttachmentReference,
        chooseDestination: @MainActor (String) async -> URL? = { name in
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            return await panel.begin() == .OK ? panel.url : nil
        }
    ) async {
        guard let origin = fileAccess else { return }
        do {
            guard let destination = await chooseDestination(attachment.name), fileAccess == origin else { return }
            let source = try await cachedDownload(attachment)
            guard fileAccess == origin else { return }
            try await Self.writeDownload(from: source, to: destination)
        } catch { if fileAccess == origin { notice = error.localizedDescription } }
    }

    func loadCodeSample(_ attachment: AttachmentReference) async -> CodeSample? {
        guard !access.locked, let key = session?.conversationKey, attachment.kind == .file,
              attachment.fileID != nil, AttachmentPolicy.isDeveloperFile(attachment.name),
              (attachment.byteCount ?? 0) <= AttachmentPolicy.maxBytes else { return nil }
        let token = generation, epoch = historyEpoch
        guard let url = try? await cachedDownload(attachment), !Task.isCancelled else { return nil }
        let result = await Task.detached(priority: .utility) { CodeSample.read(url) }.value
        guard isCurrent(token, key: key), historyEpoch == epoch, !access.locked else { return nil }
        return result
    }

    func loadThumbnail(_ attachment: AttachmentReference) async -> Data? {
        guard attachment.kind == .image, let key = session?.conversationKey else { return nil }
        let id = (attachment.fileID ?? attachment.id) as NSString
        if let data = thumbnails.object(forKey: id) { return data as Data }
        let token = generation, epoch = historyEpoch
        do {
            let url = try await cachedDownload(attachment)
            try Task.checkCancellation()
            let data = await Task.detached(priority: .utility) { ThumbnailRenderer.render(url: url) }.value
            guard let data, isCurrent(token, key: key), historyEpoch == epoch else { return nil }
            thumbnails.setObject(data as NSData, forKey: id, cost: data.count)
            return data
        } catch { return nil }
    }

    func exportDraggedAttachment(_ attachment: AttachmentReference, to destination: URL,
                                 conversation: ConversationKey) async throws {
        guard session?.conversationKey == conversation else { throw DotChatError.accountChanged }
        let token = generation
        do {
            let source = try await cachedDownload(attachment)
            guard isCurrent(token, key: conversation) else { throw CancellationError() }
            try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                         appropriateFor: destination, create: true)
                defer { try? fm.removeItem(at: staging) }
                let copy = staging.appendingPathComponent(destination.lastPathComponent)
                try fm.copyItem(at: source, to: copy)
                var coordinationError: NSError?
                var moveError: (any Error)?
                NSFileCoordinator().coordinate(writingItemAt: destination, options: [], error: &coordinationError) { url in
                    do { try fm.moveItem(at: copy, to: url) }
                    catch { moveError = error }
                }
                if let coordinationError { throw coordinationError }
                if let moveError { throw moveError }
            }.value
        } catch {
            if isCurrent(token, key: conversation) { notice = "Couldn’t save the dragged attachment. " + error.localizedDescription }
            throw error
        }
    }

    private func cachedDownload(_ attachment: AttachmentReference) async throws -> URL {
        let id = attachment.fileID ?? attachment.id
        if let file = downloadedFiles[id], FileManager.default.fileExists(atPath: file.path) { return file }
        let token = generation, epoch = historyEpoch
        if let pending = downloadTasks[id] {
            let file = try await pending.value
            guard generation == token, historyEpoch == epoch else { throw CancellationError() }
            return file
        }
        let service = self.service
        let pending = Task { try await service.download(attachment) }
        downloadTasks[id] = pending
        defer { if generation == token && historyEpoch == epoch { downloadTasks[id] = nil } }
        let file = try await pending.value
        guard generation == token, historyEpoch == epoch else {
            discardTemporaryDownload(file)
            throw CancellationError()
        }
        downloadedFiles[id] = file
        return file
    }

    nonisolated static func writeDownload(from source: URL, to destination: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                     appropriateFor: destination, create: true)
            defer { try? fm.removeItem(at: staging) }
            let copy = staging.appendingPathComponent(destination.lastPathComponent)
            try fm.copyItem(at: source, to: copy)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: copy)
            } else {
                try fm.moveItem(at: copy, to: destination)
            }
        }.value
    }

    private func resetSessionOperations() {
        invalidateFileAccess()
        fullSaveNeeded = true
        isLoadingOlder = false
        refreshing = false
        earlierSearchTask?.cancel()
        earlierSearchTask = nil
        uploadProgress = [:]
        previewingAttachmentID = nil
        for download in downloadTasks.values { download.cancel() }
        downloadTasks.removeAll()
    }

    private func discardTemporaryDownload(_ file: URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("dotChat-downloads", isDirectory: true)
        let folder = file.deletingLastPathComponent()
        guard UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL else { return }
        // Never remove a Finder export or an arbitrary service-provided URL.
        try? fm.removeItem(at: file)
        if (try? fm.contentsOfDirectory(atPath: folder.path).isEmpty) == true {
            try? fm.removeItem(at: folder)
        }
    }

    private func discardDownloads() {
        previewURL = nil
        previewingAttachmentID = nil
        for download in downloadTasks.values { download.cancel() }
        downloadTasks.removeAll()
        for file in downloadedFiles.values { discardTemporaryDownload(file) }
        downloadedFiles.removeAll()
        thumbnails.removeAllObjects()
    }

    private func clearConversationExtras() {
        presentedThread = nil
        libraryTab = nil
        legacySavedIDs = []
        firstUnreadID = nil
        hasNewMessages = false
        lastSynced = nil
        messageJump = nil
        isNearBottom = true
        discardDownloads()
    }

    func clearLocalCache() async {
        guard !isSending, !isConnecting, var current = snapshotForSaving(), let cache else { return }
        saveTask?.cancel(); saveTask = nil
        let token = generation
        let key = current.session.conversationKey
        historyEpoch = UUID()
        earlierSearchTask?.cancel()
        current.syncedThroughID = nil
        current.messages = []
        current.olderCursor = nil
        current.contiguousHistoryStart = nil
        isNearBottom = true
        firstUnreadID = nil
        hasNewMessages = false
        discardDownloads()
        snapshot = current
        do {
            try await cache.save(current)
            guard isCurrent(token, key: key) else { return }
            notice = "Downloaded history cleared. Saved messages, drafts and pending messages are kept."
        } catch {
            if isCurrent(token, key: key) { notice = error.localizedDescription }
        }
    }

    func exportDiagnostics() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development"
        let sync = lastSynced?.ISO8601Format() ?? "none"
        let lines = ["dotChat diagnostics", "Build: " + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "development"),
                     "Last sync: " + sync, "Earlier history available: \(snapshot?.olderCursor != nil)",
                     "Unconfirmed deliveries: \(snapshot?.pendingSends.filter { $0.delivery == .uncertain }.count ?? 0)",
                     "Active downloads: \(downloadTasks.count)", "Version: \(version)", "System: \(ProcessInfo.processInfo.operatingSystemVersionString)",
                     "Connection: \(status.rawValue)", "Demo: \(isDemo)", "Downloaded messages: \(snapshot?.messages.count ?? 0)",
                     "Pending messages: \(snapshot?.pendingSends.count ?? 0)"]
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "dotChat-diagnostics.txt"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
            catch { self.notice = "Couldn’t export diagnostics. " + error.localizedDescription }
        }
    }

    func openChatGPT() { NSWorkspace.shared.open(URL(string: "https://chatgpt.com/dots")!) }
    func openOfficial(_ url: URL) {
        guard url.scheme == "https", let host = url.host, host == "chatgpt.com" || host.hasSuffix(".chatgpt.com") else { return }
        NSWorkspace.shared.open(url)
    }
    func signIn() async {
        guard let live = service as? LiveDotService else { return }
        do {
            let url = try await live.signInURL()
            isSigningIn = true
            NSWorkspace.shared.open(url)
            notice = "Finish signing in in your browser, then reconnect here."
        } catch { notice = error.localizedDescription }
    }
    func copyLoginCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("codex login", forType: .string)
        notice = "Copied “codex login”. Run it in Terminal, then reconnect."
    }

    private func handle(_ event: DotEvent) {
        switch event {
        case .message(let message):
            if var current = snapshot {
                let isNew = !current.messages.contains(where: { $0.id == message.id })
                apply([message], to: &current)
                snapshot = current
                lastSynced = .now
                if isNew { recordIncoming(message, notify: true) }
                scheduleSave()
            }
        case .messageChanged(let id): requestRefresh(messageID: id)
        case .connection(let value):
            if value == .authenticationRequired {
                persistBeforeAccountLoss()
                invalidateAccount(keepStatus: true)
            }
            status = value
            if value != .connected { isWorking = false; inlineActivity = nil }
        case .working(let value): isWorking = value
        case .activity(let value): inlineActivity = value
        case .profile(let session):
            if snapshot?.session.conversationKey == session.conversationKey {
                if snapshot?.session != session { snapshot?.session = session; scheduleSave() }
            } else if snapshot != nil && !isConnecting { persistBeforeAccountLoss(); invalidateAccount() }
        case .historyInvalidated:
            requestRefresh()
        case .notice(let message): notice = message
        }
    }

    private func requestRefresh(messageID: String? = nil) {
        guard snapshot != nil else { return }
        if let messageID, snapshot?.messages.contains(where: { $0.id == messageID }) == true {
            changedMessageIDs.insert(messageID)
        } else { refreshRequested = true }
        drainRefreshRequests()
    }

    private func drainRefreshRequests() {
        guard refreshTask == nil, !refreshing, !isConnecting, let key = session?.conversationKey,
              refreshRequested || !changedMessageIDs.isEmpty else { return }
        let token = generation
        refreshTask = Task { [weak self] in
            guard let self else { return }
            while self.isCurrent(token, key: key), !Task.isCancelled,
                  self.refreshRequested || !self.changedMessageIDs.isEmpty {
                if self.refreshRequested {
                    self.refreshRequested = false
                    await self.refresh()
                } else if let id = self.changedMessageIDs.sorted().first {
                    self.changedMessageIDs.remove(id)
                    await self.refreshMessage(id)
                }
            }
            if self.generation == token { self.refreshTask = nil }
        }
    }

    /// Re-read the page containing an edited/reacted-to message, including older
    /// loaded history, without resetting pagination or jumping the transcript.
    private func refreshMessage(_ id: String) async {
        guard let current = snapshot, let index = current.messages.firstIndex(where: { $0.id == id }) else { return }
        let epoch = historyEpoch
        let target = current.messages[index]
        guard target.createdAt >= (historyCutoff ?? .distantPast) || isSaved(id) else { return }
        let token = generation, key = current.session.conversationKey
        var cursor = current.messages.dropFirst(index + 1).first(where: { $0.delivery == .sent && $0.deletedAt == nil })?.id
        var visited: Set<String> = []
        do {
            while !Task.isCancelled {
                let page = try await service.history(before: cursor)
                guard isCurrent(token, key: key), historyEpoch == epoch else { return }
                if var latest = snapshot {
                    apply(page.messages, to: &latest)
                    snapshot = latest
                    scheduleSave()
                }
                if page.messages.contains(where: { $0.id == id }) { return }
                if let oldest = page.messages.map(\.createdAt).min(), oldest < target.createdAt { return }
                guard let next = page.olderCursor, next != cursor, visited.insert(next).inserted else { return }
                cursor = next
            }
        } catch {
            if isCurrent(token, key: key), !(error is CancellationError) { handleRefreshError(error) }
        }
    }

    private func handleRefreshError(_ error: Error) {
        switch error as? DotChatError {
        case .accountChanged, .authenticationRequired, .dotUnavailable:
            handleConnectionError(error)
        default:
            notice = "Couldn’t refresh the conversation. " + error.localizedDescription
        }
    }

    private func handleConnectionError(_ error: Error) {
        if let error = error as? DotChatError {
            switch error {
            case .authenticationRequired: persistBeforeAccountLoss(); status = .authenticationRequired; invalidateAccount(keepStatus: true)
            case .accountChanged: persistBeforeAccountLoss(); invalidateAccount()
            case .dotUnavailable: status = .unavailable
            default: status = .disconnected
            }
        } else { status = .disconnected }
        notice = error.localizedDescription
    }

    private func persistBeforeAccountLoss() {
        saveTask?.cancel(); saveTask = nil
        guard let current = snapshotForSaving(), let cache else { return }
        Task { try? await cache.save(current) }
    }

    private func invalidateAccount(keepStatus: Bool = false) {
        generation = UUID()
        resetSessionOperations()
        clearConversationExtras()
        saveTask?.cancel(); saveTask = nil
        eventTask?.cancel(); deliveryTask?.cancel()
        refreshTask?.cancel(); refreshTask = nil; refreshRequested = false; changedMessageIDs.removeAll()
        closeSearch(restorePosition: false)
        snapshot = nil; draft = ""; draftAttachments = []
        thumbnails.removeAllObjects()
        isWorking = false; inlineActivity = nil; isSending = false; isConnecting = false
        if !keepStatus { status = .authenticationRequired }
    }

    private func isCurrent(_ token: UUID, key: ConversationKey) -> Bool {
        generation == token && snapshot?.session.conversationKey == key
    }
    private func replacePending(_ pending: PendingSend) {
        guard let index = snapshot?.pendingSends.firstIndex(where: { $0.id == pending.id }) else { return }
        snapshot?.pendingSends[index] = pending
    }
    private func markInterruptedDeliveries() {
        guard var current = snapshot else { return }
        for index in current.pendingSends.indices where current.pendingSends[index].delivery == .sending {
            current.pendingSends[index].delivery = .uncertain
        }
        snapshot = current
    }
    private func snapshotForSaving() -> ConversationSnapshot? {
        guard var current = snapshot else { return nil }
        current.draft = draft; current.draftAttachments = draftAttachments
        for index in current.pendingSends.indices where current.pendingSends[index].delivery == .sending {
            current.pendingSends[index].delivery = .uncertain
        }
        return current
    }
    private func scheduleSave(draftOnly: Bool = false) {
        if !draftOnly { fullSaveNeeded = true }
        saveTask?.cancel()
        guard let current = snapshotForSaving(), let cache else { return }
        let token = generation
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            guard let self, self.generation == token else { return }
            do {
                if self.fullSaveNeeded {
                    try await cache.save(current)
                    if !Task.isCancelled, self.generation == token { self.fullSaveNeeded = false }
                } else {
                    try await cache.saveDraft(current)
                }
            } catch {
                if self.generation == token {
                    self.fullSaveNeeded = true
                    self.notice = "Couldn’t save the local conversation cache."
                }
            }
        }
    }
    private func persistNow() async throws {
        guard let current = snapshotForSaving(), let cache else {
            throw DotChatError.transport("Local storage is unavailable. Reopen dotChat before sending.")
        }
        try await cache.save(current)
    }
    private func stagingDirectory(for id: UUID) throws -> URL {
        let root: URL
        if let demoStagingRoot { root = demoStagingRoot }
        else {
            root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
                .appendingPathComponent("dotChat/Staged", isDirectory: true)
        }
        let url = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }
    private func cleanStagedFiles(_ attachments: [PendingAttachment]) {
        for attachment in attachments {
            let directory = attachment.localURL.deletingLastPathComponent()
            guard directory.lastPathComponent == attachment.id.uuidString,
                  directory.deletingLastPathComponent().lastPathComponent == "Staged" else { continue }
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

import ImageIO
private enum ThumbnailRenderer {
    nonisolated static func render(url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true,
                 kCGImageSourceThumbnailMaxPixelSize: 700,
                 kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
