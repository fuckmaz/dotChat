import Foundation
import Testing
import DotChatCore
@testable import dotChat

@Test @MainActor func reconnectPreservesTheCurrentDraft() async throws {
    let cache = try ConversationCache.make(inMemory: true)
    let service = MockDotService()
    let model = ChatViewModel(service: service, isDemo: true, cache: cache)
    await model.connect()
    model.draft = "A draft worth keeping"
    model.draftChanged()
    await model.connect()
    #expect(model.draft == "A draft worth keeping")
    await model.disconnect()
}

@Test @MainActor func clearingDownloadedHistoryPreservesDraftAndPendingIdentity() async throws {
    let cache = try ConversationCache.make(inMemory: true)
    let model = ChatViewModel(service: MockDotService(), isDemo: true, cache: cache)
    await model.connect()
    let request = UUID()
    let uploaded = UploadedAttachment(id: "uploaded-file", name: "Notes.pdf", mimeType: "application/pdf", byteCount: 123)
    let attachment = PendingAttachment(localURL: URL(fileURLWithPath: "/tmp/synthetic-attachment.pdf"), uploaded: uploaded)
    model.draft = "Keep this draft"
    model.draftAttachments = [attachment]
    model.snapshot?.pendingSends = [PendingSend(id: request, text: "Unconfirmed", attachments: [attachment], delivery: .uncertain)]
    await model.clearLocalCache()
    #expect(model.snapshot?.messages.isEmpty == true)
    #expect(model.draft == "Keep this draft")
    #expect(model.draftAttachments.first?.id == attachment.id)
    #expect(model.snapshot?.pendingSends.first?.id == request)
    #expect(model.snapshot?.pendingSends.first?.attachments.first?.uploaded?.id == "uploaded-file")
    let restored = try await cache.load(for: MockDotService.session.conversationKey)
    #expect(restored?.pendingSends.first?.id == request)
    #expect(restored?.draft == "Keep this draft")
    await model.disconnect()
}

@Test @MainActor func authenticationLossRemovesPreviousIdentityFromView() async throws {
    let service = EventTestService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    #expect(model.session != nil)
    model.draft = "Account-specific draft"
    await service.emit(.connection(.authenticationRequired))
    for _ in 0..<20 where model.session != nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.session == nil)
    #expect(model.draft.isEmpty)
    #expect(!model.canSend)
    await model.disconnect()
}

@Test @MainActor func staleHistoryCannotReappearAfterDisconnect() async throws {
    let service = DelayedHistoryService()
    let model = ChatViewModel(service: service, isDemo: true)
    let connection = Task { await model.connect() }
    for _ in 0..<50 {
        if await service.waiting { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    await model.disconnect()
    await service.release()
    await connection.value
    #expect(model.session == nil)
    #expect(model.messages.isEmpty)
    #expect(model.status == .disconnected)
}

@Test @MainActor func historyInvalidationCannotReconnectAfterDisconnect() async throws {
    let service = EventTestService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    await service.emit(.historyInvalidated)
    await model.disconnect()
    try await Task.sleep(for: .milliseconds(50))
    #expect(await service.connectCount == 1)
    #expect(model.session == nil)
    #expect(model.status == .disconnected)
}

@Test @MainActor func profileEventDuringConnectAllowsValidatedAccountSwitch() async throws {
    let service = EventTestService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.draft = "Old account draft"
    var next = MockDotService.session
    next.account.accountID = "other-workspace"
    next.user = UserProfile(id: "other-user", name: "Other account")
    next.dot.roomID = "other-room"
    await service.setSession(next)
    await model.connect()
    #expect(model.session?.conversationKey == next.conversationKey)
    #expect(model.draft.isEmpty)
    #expect(model.status == .connected)
    await model.disconnect()
}

private actor EventTestService: DotService {
    var continuation: AsyncStream<DotEvent>.Continuation?
    var currentSession = MockDotService.session
    var connectCount = 0
    func setSession(_ session: DotSession) { currentSession = session }
    func connect() async throws -> DotSession {
        connectCount += 1
        continuation?.yield(.profile(currentSession))
        await Task.yield()
        return currentSession
    }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage { MessagePage(messages: []) }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw DotChatError.notConnected }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { continuation = $0 } }
    func disconnect() async { continuation?.finish() }
    func emit(_ event: DotEvent) { continuation?.yield(event) }
}

private actor DelayedHistoryService: DotService {
    var waiter: CheckedContinuation<MessagePage, Never>?
    var waiting: Bool { waiter != nil }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage {
        await withCheckedContinuation { waiter = $0 }
    }
    func release() { waiter?.resume(returning: MessagePage(messages: [Message(id: "late", senderID: "demo-dot", role: .assistant, text: "Old account")])); waiter = nil }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw DotChatError.notConnected }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { _ in } }
    func disconnect() async {}
}

@Test @MainActor func invalidationDuringRefreshTriggersAFollowupFetch() async throws {
    let service = RefreshRaceService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    await service.invalidate()
    for _ in 0..<50 {
        if await service.waiting { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    await service.publishFinalMessageAndRelease()
    for _ in 0..<50 where model.messages.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.messages.first?.text == "Final reply")
    #expect(await service.historyCalls >= 3)
    await model.disconnect()
}

private actor RefreshRaceService: DotService {
    var continuation: AsyncStream<DotEvent>.Continuation?
    var waiter: CheckedContinuation<MessagePage, Never>?
    var historyCalls = 0
    var final = false
    var waiting: Bool { waiter != nil }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage {
        historyCalls += 1
        if historyCalls == 2 { return await withCheckedContinuation { waiter = $0 } }
        return MessagePage(messages: final ? [Message(id: "final", senderID: "demo-dot", role: .assistant, text: "Final reply")] : [])
    }
    func invalidate() { continuation?.yield(.historyInvalidated) }
    func publishFinalMessageAndRelease() {
        final = true
        continuation?.yield(.historyInvalidated)
        waiter?.resume(returning: MessagePage(messages: [])); waiter = nil
    }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw DotChatError.notConnected }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { continuation = $0 } }
    func disconnect() async { continuation?.finish(); waiter?.resume(returning: MessagePage(messages: [])); waiter = nil }
}

@Test @MainActor func explicitRejectionIsEditableAndLostAcknowledgmentRemainsUncertain() async throws {
    for (error, expected) in [(DotChatError.invalidAttachment("Unsupported file"), DeliveryState.failed),
                              (DotChatError.deliveryUncertain, DeliveryState.uncertain)] {
        let model = ChatViewModel(service: RejectingSendService(error: error), isDemo: true)
        await model.connect()
        model.draft = "Immutable publication"
        model.send()
        for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let pending = try #require(model.snapshot?.pendingSends.first)
        #expect(pending.delivery == expected)
        model.editFailed(pending.id)
        if expected == .failed {
            #expect(model.draft == "Immutable publication")
            #expect(model.snapshot?.pendingSends.isEmpty == true)
        } else {
            #expect(model.draft.isEmpty)
            #expect(model.snapshot?.pendingSends.first?.id == pending.id)
        }
        await model.disconnect()
    }
}

private actor RejectingSendService: DotService {
    let error: DotChatError
    init(error: DotChatError) { self.error = error }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage { MessagePage(messages: []) }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw error }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw error }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw error }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { _ in } }
    func disconnect() async {}
}

@Test @MainActor func findKeepsContextAndNavigatesBodyAndAttachmentMatches() async throws {
    let model = ChatViewModel(service: MockDotService(), isDemo: true)
    await model.connect()
    let date = Date(timeIntervalSince1970: 1_000)
    model.snapshot?.messages = [
        Message(id: "first", senderID: "u", role: .user, text: "Café plans", createdAt: date),
        Message(id: "context", senderID: "d", role: .assistant, text: "Surrounding conversation", createdAt: date.addingTimeInterval(1)),
        Message(id: "file", senderID: "d", role: .assistant, text: "Here is the document",
                attachments: [AttachmentReference(id: "a", name: "CAFE-notes.pdf")], createdAt: date.addingTimeInterval(2))
    ]
    model.openSearch()
    model.searchText = "  cafe  "
    #expect(model.messages.map(\.id) == ["first", "context", "file"])
    #expect(model.searchResultIDs == ["first", "file"])
    #expect(model.activeSearchResultID == "file")
    #expect(model.searchResultLabel == "2 of 2")
    model.moveSearchResult(forward: true)
    #expect(model.activeSearchResultID == "first")
    model.moveSearchResult(forward: false)
    #expect(model.activeSearchResultID == "file")
    model.searchText = "surrounding"
    #expect(model.activeSearchResultID == "context")
    model.searchText = "not present"
    #expect(model.searchResultLabel == "No matches")
    #expect(model.messages.count == 3)
    model.searchText = "  \n "
    #expect(model.searchResultIDs.isEmpty)
    await model.disconnect()
}

@Test @MainActor func findSelectionSurvivesNewMessagesWithoutJumpingToLatest() async throws {
    let service = EventTestService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.snapshot?.messages = [Message(id: "old", senderID: "u", role: .user, text: "coffee")]
    model.openSearch(); model.searchText = "coffee"
    let scroll = model.scrollToLatestRequest
    await service.emit(.message(Message(id: "new", senderID: "d", role: .assistant, text: "coffee too", createdAt: .now.addingTimeInterval(1))))
    for _ in 0..<50 where model.messages.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.searchResultIDs.count == 2)
    #expect(model.activeSearchResultID == "old")
    #expect(model.scrollToLatestRequest == scroll)
    model.isNearBottom = false
    model.jumpToLatest()
    #expect(!model.showingSearch)
    #expect(!model.searchShouldRestorePosition)
    #expect(model.isNearBottom && !model.hasNewMessages)
    #expect(model.scrollToLatestRequest != scroll)
    await model.disconnect()
}

@Test @MainActor func findClosesCleanlyAndNeverLeaksAcrossAccountLoss() async throws {
    let service = EventTestService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.openSearch(); model.searchText = "private query"
    let focus = model.searchFocusRequest
    model.openSearch()
    #expect(model.searchFocusRequest != focus)
    #expect(model.searchText == "private query")
    model.closeSearch()
    #expect(model.searchShouldRestorePosition && model.searchText.isEmpty)
    model.openSearch(); model.searchText = "private query"
    await service.emit(.connection(.authenticationRequired))
    for _ in 0..<50 where model.session != nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!model.showingSearch && model.searchText.isEmpty)
    #expect(model.activeSearchResultID == nil)
    await model.disconnect()
}

import AppKit
import SwiftUI

@Test @MainActor func renderFindAndLargeTextAtMinimumWindowSize() async throws {
    try await renderChatSnapshot(dark: true, width: 560, height: 480,
        filename: "daily-find-large-560.png", textSize: .extraLarge) { model in
        model.openSearch(); model.searchText = "focus"; model.searchDate = .now
        model.draft = "A comfortable place to keep writing."
    }
}

@Test @MainActor func renderOfflineDraftAtMinimumWindowSize() async throws {
    try await renderChatSnapshot(dark: false, width: 560, height: 480,
        filename: "daily-offline-560.png") { model in
        model.status = .disconnected
        model.draft = "Keep this thought while offline."
        #expect(!model.canSend)
    }
}

@Test @MainActor func renderNativeChatLightAppearance() async throws {
    try await renderChatSnapshot(dark: false, width: 590, height: 810)
}

@Test @MainActor func renderNativeChatDarkAppearance() async throws {
    try await renderChatSnapshot(dark: true, width: 590, height: 810)
}

@Test @MainActor func renderMessageReactionsDarkAppearance() async throws {
    try await renderChatSnapshot(dark: true, filename: "reactions-dark.png") { model in
        model.snapshot?.messages[0].reactions = ["demo-dot-member": "❤️"]
        model.snapshot?.messages[1].reactions = ["demo-user": "👍"]
        model.snapshot?.messages[2].reactions = ["demo-dot-member": "👍🏽", "demo-user": "👍🏽"]
    }
}

@Test @MainActor func renderMessageReactionsAtMinimumWidthLightAppearance() async throws {
    try await renderChatSnapshot(dark: false, width: 560, filename: "reactions-light-560.png") { model in
        model.snapshot?.messages[0].reactions = ["demo-dot-member": "❤️"]
        model.snapshot?.messages[2].text = "OK"
        model.snapshot?.messages[2].reactions = ["demo-dot-member": "👍🏽", "demo-user": "👍🏽"]
    }
}

@Test @MainActor func olderMessageReactionsUpdateAndClearWithoutResettingPaginationOrScroll() async throws {
    let service = ReactionUpdateService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.snapshot?.messages.insert(await service.originalOlder(), at: 0)
    model.snapshot?.olderCursor = "saved-oldest-cursor"
    model.isNearBottom = false
    let scroll = model.scrollToLatestRequest
    await service.setReactions(["dot-member": "❤️"])
    await service.emitChange()
    for _ in 0..<80 where model.snapshot?.messages.first?.reactions.isEmpty != false {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.snapshot?.messages.first?.reactions == ["dot-member": "❤️"])
    #expect(model.snapshot?.olderCursor == "saved-oldest-cursor")
    #expect(model.scrollToLatestRequest == scroll)
    #expect(!model.hasNewMessages)
    #expect(await service.lastCursor() == "newer")
    await service.setReactions([:])
    await service.emitChange()
    for _ in 0..<80 where model.snapshot?.messages.first?.reactions.isEmpty != true {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.snapshot?.messages.first?.reactions.isEmpty == true)
    #expect(model.snapshot?.olderCursor == "saved-oldest-cursor")
    await model.disconnect()
}

@Test @MainActor func delayedReactionRefreshCannotRestoreDisconnectedConversation() async throws {
    let service = ReactionUpdateService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.snapshot?.messages.insert(await service.originalOlder(), at: 0)
    await service.setReactions(["dot-member": "❤️"], pause: true)
    await service.emitChange()
    for _ in 0..<80 where !(await service.waiting) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(await service.waiting)
    await model.disconnect()
    await service.release()
    try await Task.sleep(for: .milliseconds(30))
    #expect(model.snapshot == nil)
    #expect(model.status == .disconnected)
}

@Test @MainActor func renderNativeActivityAtMinimumWidth() async throws {
    try await renderChatSnapshot(dark: true, width: 560,
        activity: DotActivity(kind: .tools, text: "Searching the web…", emoji: "🔎"), filename: "dark-activity-560.png")
}

@Test @MainActor func glassComposerKeepsMultilineDraftVisibleAtMinimumWindowSize() async throws {
    try await renderChatSnapshot(dark: true, width: 560, height: 480,
        activity: DotActivity(kind: .tools, text: "Reviewing your attached documents…"),
        opaqueControls: false, filename: "glass-draft-560-480.png") { model in
            model.draft = (1...6).map { "Draft line \($0): a small next step." }.joined(separator: "\n")
            model.draftAttachments = [PendingAttachment(localURL: URL(fileURLWithPath: "/tmp/synthetic-notes.txt"))]
        }
}

@Test @MainActor func opaqueGlassFallbackKeepsSearchAndComposerVisibleInLightAppearance() async throws {
    try await renderChatSnapshot(dark: false, width: 560,
        filename: "glass-opaque-light-560.png") { model in
            model.showingSearch = true
            model.draft = "A draft stays editable while searching the conversation."
        }
}

@Test @MainActor func opaqueGlassFallbackKeepsSearchAndComposerVisibleInDarkAppearance() async throws {
    try await renderChatSnapshot(dark: true, width: 560,
        filename: "glass-opaque-dark-560.png") { model in
            model.showingSearch = true
            model.draft = "A draft stays editable while searching the conversation."
        }
}

@Test @MainActor func opaqueConnectionViewFitsMinimumWindowSize() async throws {
    try await renderChatSnapshot(dark: true, width: 560, height: 480,
        filename: "glass-connection-560-480.png") { model in
            model.snapshot = nil
            model.status = .disconnected
        }
}

@Test @MainActor func activitySurvivesInlineStopWhileRoomIsWorkingAndClearsOnDisconnect() async throws {
    let service = EventTestService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    await service.emit(.working(true))
    await service.emit(.activity(DotActivity(kind: .tools, text: "Searching files")))
    for _ in 0..<50 where model.activity?.text != "Searching files" { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.activity?.text == "Searching files")
    #expect(model.statusLabel == "Searching files")
    await service.emit(.activity(nil))
    for _ in 0..<50 where model.inlineActivity != nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.activity?.kind == .working)
    await model.disconnect()
    #expect(model.activity == nil)
    #expect(model.inlineActivity == nil)
    #expect(!model.isWorking)
}

@MainActor
private func renderChatSnapshot(dark: Bool, width: CGFloat = 700, height: CGFloat = 720,
                                activity: DotActivity? = nil, opaqueControls: Bool = true,
                                filename: String? = nil, textSize: ChatTextSize = .standard, expectedDragButtons: Int? = nil,
                                configure: ((ChatViewModel) -> Void)? = nil) async throws {
    let model = ChatViewModel(service: MockDotService(), isDemo: true)
    await model.start()
    model.inlineActivity = activity
    configure?(model)
    let suite = "dotChat-render-\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suite))
    preferences.set(textSize.rawValue, forKey: ChatTextSize.preferenceKey)
    defer { preferences.removePersistentDomain(forName: suite) }
    let view = ConversationWindow(model: model)
        .defaultAppStorage(preferences)
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.opaqueChatControls, opaqueControls)
    let host = NSHostingController(rootView: view)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.isReleasedWhenClosed = false
    window.title = "dotChat — Demo"
    window.contentViewController = host
    host.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
    host.view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(500))
    host.view.layoutSubtreeIfNeeded()
    let captureView = window.contentView?.superview ?? host.view
    captureView.layoutSubtreeIfNeeded()
    if model.session != nil {
        let editor = try #require(firstComposer(in: host.view))
        let scroll = try #require(editor.enclosingScrollView)
        let editorFrame = scroll.convert(scroll.bounds, to: captureView)
        #expect(editorFrame.width > 100)
        #expect(editorFrame.height >= 26)
        #expect(captureView.bounds.insetBy(dx: -1, dy: -1).contains(editorFrame))
        #expect(editor.string == model.draft)
        #expect(editor.font?.pointSize == textSize.points)
        if model.showingSearch { #expect(window.firstResponder !== editor) }
    }
    if let expectedDragButtons {
        func buttons(in view: NSView) -> [AttachmentDragButton.DragButton] {
            if let button = view as? AttachmentDragButton.DragButton { return [button] }
            return view.subviews.flatMap { buttons(in: $0) }
        }
        let controls = buttons(in: host.view)
        #expect(controls.count == expectedDragButtons)
        for control in controls {
            #expect(control.title.isEmpty && control.alternateTitle.isEmpty)
            #expect(control.accessibilityLabel() == "Preview " + (control.attachment?.name ?? ""))
        }
    }
    try writeSnapshot(captureView, window: window, filename: filename ?? (dark ? "dark.png" : "light.png"))
    #expect(captureView.bounds.width >= width)
    if width == 400 { #expect(captureView.bounds.width <= 401) }
    await model.disconnect()
    window.close()
}

@MainActor private func firstComposer(in view: NSView) -> ComposerTextView? {
    if let editor = view as? ComposerTextView { return editor }
    for subview in view.subviews {
        if let editor = firstComposer(in: subview) { return editor }
    }
    return nil
}

private actor ReactionUpdateService: DotService {
    private var continuation: AsyncStream<DotEvent>.Continuation?
    private let older = Message(id: "older", senderID: "demo-user", role: .user, text: "Earlier message",
                                createdAt: Date(timeIntervalSince1970: 100))
    private let newer = Message(id: "newer", senderID: "demo-dot", role: .assistant, text: "Recent reply",
                                createdAt: Date(timeIntervalSince1970: 200))
    private var reactions: [String: String] = [:]
    private var cursor: String?
    private var pause = false
    private var gate: CheckedContinuation<Void, Never>?
    var waiting: Bool { gate != nil }
    func originalOlder() -> Message { older }
    func lastCursor() -> String? { cursor }
    func setReactions(_ value: [String: String], pause: Bool = false) { reactions = value; self.pause = pause }
    func emitChange() { continuation?.yield(.messageChanged(older.id)) }
    func release() { gate?.resume(); gate = nil }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage {
        cursor = before
        guard before != nil else { return MessagePage(messages: [newer]) }
        var updated = older
        updated.reactions = reactions
        if pause { await withCheckedContinuation { gate = $0 } }
        return MessagePage(messages: [updated], olderCursor: "server-cursor-must-not-replace-current")
    }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw DotChatError.notConnected }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { continuation = $0 } }
    func disconnect() async { continuation?.finish() }
}

@Test @MainActor func uncertainRetryFindsAcknowledgmentOnAnOlderPage() async throws {
    let id = UUID()
    let createdAt = Date.now.addingTimeInterval(-120)
    let service = OlderAcknowledgmentService(request: id, date: createdAt)
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.snapshot?.pendingSends = [PendingSend(id: id, text: "Earlier publication", createdAt: createdAt, delivery: .uncertain)]
    model.retry(id)
    for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(10)) }
    #expect(await service.sendCalls == 0)
    #expect(await service.olderCalls == 1)
    #expect(model.snapshot?.pendingSends.isEmpty == true)
    #expect(model.messages.contains(where: { $0.requestID == id }))
    await model.disconnect()
}

private actor OlderAcknowledgmentService: DotService {
    let request: UUID
    let date: Date
    var sendCalls = 0
    var olderCalls = 0
    init(request: UUID, date: Date) { self.request = request; self.date = date }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage {
        if before != nil {
            olderCalls += 1
            return MessagePage(messages: [Message(id: "old-ack", senderID: "demo-user", role: .user,
                text: "Earlier publication", createdAt: date, requestID: request)])
        }
        return MessagePage(messages: [Message(id: "new", senderID: "demo-dot", role: .assistant,
            text: "Recent message", createdAt: date.addingTimeInterval(60))], olderCursor: "older-page")
    }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message {
        sendCalls += 1
        throw DotChatError.transport("Unexpected duplicate send")
    }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { _ in } }
    func disconnect() async {}
}

@Test @MainActor func coldOfflineLaunchRestoresOnlyTheLocallyVerifiedAccount() async throws {
    for matches in [true, false] {
        let cache = try ConversationCache.make(inMemory: true)
        let saved = ConversationSnapshot(session: MockDotService.session,
            messages: [Message(id: "cached", senderID: "demo-user", role: .user, text: "Cached conversation")], draft: "Offline draft")
        try await cache.save(saved)
        let suite = "dotChat.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(saved.session.conversationKey), forKey: "lastConversationKey")
        let account = matches ? saved.session.account : AccountIdentity(accountID: "different", userID: "other")
        let model = ChatViewModel(service: OfflineIdentityService(account: account), isDemo: false, cache: cache, defaults: defaults)
        await model.connect()
        if matches {
            #expect(model.messages.first?.text == "Cached conversation")
            #expect(model.draft == "Offline draft")
        } else {
            #expect(model.session == nil)
            #expect(model.messages.isEmpty)
            #expect(model.draft.isEmpty)
        }
        #expect(model.status == .disconnected)
        #expect(!model.canSend)
        await model.disconnect()
    }
}

private actor OfflineIdentityService: DotService {
    let account: AccountIdentity
    init(account: AccountIdentity) { self.account = account }
    func currentAccountIdentity() async throws -> AccountIdentity? { account }
    func connect() async throws -> DotSession { throw DotChatError.transport("Offline") }
    func refreshProfile() async throws -> DotSession { throw DotChatError.transport("Offline") }
    func history(before: String?) async throws -> MessagePage { throw DotChatError.transport("Offline") }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw DotChatError.notConnected }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { _ in } }
    func disconnect() async {}
}

@Test func attachmentIconsUseMetadataAndFilenameFallbacks() {
    func icon(_ name: String, _ mime: String? = nil, kind: AttachmentKind = .file) -> AttachmentIcon {
        AttachmentIcon(AttachmentReference(id: "fixture", name: name, mimeType: mime, kind: kind))
    }
    #expect(icon("Download", "Application/PDF; version=1.7") == .pdf)
    #expect(icon("Report.PDF", "application/octet-stream") == .pdf)
    #expect(icon("Image", kind: .image) == .image)
    #expect(icon("photo.HEIC") == .image)
    #expect(icon("movie.MOV") == .video)
    #expect(icon("movie", "video/mp4") == .video)
    #expect(icon("notes", "text/plain; charset=utf-8") == .text)
    #expect(icon("notes.md") == .text)
    #expect(icon("report.docx") == .text)
    #expect(icon("Archive.zip") == .file)
    #expect(icon("Download") == .file)
    #expect(icon("Work.pdf", kind: .thread) == .external)
}

@Test @MainActor func attachmentCardsRenderWithoutAppKitTitles() async throws {
    for dark in [true, false] {
        try await renderChatSnapshot(dark: dark, width: 620, height: 580,
            filename: dark ? "attachments-dark.png" : "attachments-light.png", expectedDragButtons: 4) { model in
            let files = [("Project overview.pdf", "application/pdf"), ("Photo.jpg", "image/jpeg"),
                         ("Walkthrough.mp4", "video/mp4"), ("Notes.txt", "text/plain")]
            let attachments = files.map { name, type in
                AttachmentReference(id: name, fileID: name, name: name, mimeType: type,
                                    kind: type.hasPrefix("image") ? .image : .file)
            }
            model.snapshot?.messages = [Message(id: "example", senderID: "demo-dot", role: .assistant,
                                                text: "Here are the four files.", attachments: attachments)]
        }
    }
}

@Test @MainActor func reactionsNeverChangeMessageHeight() async throws {
    let model = ChatViewModel(service: MockDotService(), isDemo: true)
    await model.start()
    for message in model.messages.prefix(2) {
        for header in [true, false] {
            func height(_ reactions: [String: String]) -> CGFloat {
                var copy = message
                copy.reactions = reactions
                let row = MessageRow(message: copy, isSearchResult: false,
                                     startsGroup: header, model: model).frame(width: 512)
                return NSHostingView(rootView: row).fittingSize.height
            }
            let normal = height([:])
            #expect(normal > 30)
            #expect(height(["dot": "❤️"]) == normal)
            #expect(height(["dot": "👍", "user": "👍"]) == normal)
            #expect(height(["dot": "👍", "user": "❤️"]) == normal)
        }
    }
    await model.disconnect()
}

@Test @MainActor func renderReactionPairsAndFailedFile() async throws {
    for dark in [true, false] {
        try await renderChatSnapshot(dark: dark, width: 560, filename: dark ? "reaction-pairs-dark.png" : "reaction-pairs-light.png",
                                     expectedDragButtons: 0) { model in
            let now = Date.now
            model.snapshot?.messages = (0..<6).map { index in
                let user = index < 3
                let reactions = index % 3 == 1 ? [:] : ["demo-dot": "❤️", "demo-user": "👍"]
                return Message(id: "sample-\(index)", senderID: user ? "demo-user" : "demo-dot",
                               role: user ? .user : .assistant, text: user ? "OK" : "All set.",
                               createdAt: now.addingTimeInterval(Double(index - 6)), reactions: reactions)
            }
            let file = PendingAttachment(localURL: URL(fileURLWithPath: "/tmp/An unusually long project filename with a version number and a date.pdf"))
            model.snapshot?.pendingSends = [PendingSend(text: "", attachments: [file], delivery: .failed)]
        }
    }
}

@Test @MainActor func renderSettingsAndConversationSheets() async throws {
    let model = ChatViewModel(service: MockDotService(), isDemo: true)
    await model.start()
    let suite = "dotChat-panels-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let file = AttachmentReference(id: "file", fileID: "file", name: "Meeting notes.pdf", mimeType: "application/pdf")
    let message = Message(id: "example", senderID: "demo-dot", role: .assistant, text: "Notes for tomorrow.", attachments: [file])
    var answer = Message(id: "answer", senderID: "demo-user", role: .user, text: "I’ll read them tonight.")
    answer.reply = ReplyReference(parent: message)
    model.snapshot?.messages = [message, answer]
    model.snapshot?.bookmarks = [message.id: message]

    func capture(_ view: some View, _ name: String, dark: Bool) async throws {
        let host = NSHostingController(rootView: view.defaultAppStorage(defaults)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.opaqueChatControls, true)
            .environment(\.colorScheme, dark ? .dark : .light))
        host.sizingOptions = []
        let size = NSSize(width: 520, height: 452)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentViewController = host
        host.view.frame = NSRect(origin: .zero, size: size)
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        host.view.layoutSubtreeIfNeeded()
        try writeSnapshot(host.view, window: window, filename: name + (dark ? "-dark.png" : "-light.png"))
    }
    for dark in [false, true] {
        for tab in SettingsView.Tab.allCases {
            try await capture(SettingsView(model: model, selectedTab: tab), "settings-" + tab.rawValue, dark: dark)
        }
        try await capture(PromptManager(library: model.prompts), "prompts", dark: dark)
        defaults.set(true, forKey: "requireConversationUnlock")
        try await capture(LockedConversation(access: ConversationLock(defaults: defaults)), "locked", dark: dark)
        try await capture(ConversationLibrary(tab: .files, model: model, query: "notes", sort: .name), "files-find", dark: dark)
        try await capture(ConversationLibrary(tab: .saved, model: model), "saved", dark: dark)
        try await capture(ConversationLibrary(tab: .files, model: model), "files", dark: dark)
        try await capture(ReplyThreadView(parentID: message.id, model: model), "replies", dark: dark)
    }
    await model.disconnect()
}

@MainActor private func writeSnapshot(_ captureView: NSView, window: NSWindow, filename: String) throws {
    let bitmap = try #require(captureView.bitmapImageRepForCachingDisplay(in: captureView.bounds))
    window.appearance?.performAsCurrentDrawingAppearance {
        captureView.cacheDisplay(in: captureView.bounds, to: bitmap)
    }
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let directory = project.appendingPathComponent("artifacts/screenshots", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
    #expect(bitmap.pixelsWide >= Int(captureView.bounds.width))
    #expect(data.count > 10_000)
}

@Test @MainActor func renderEmptyFilteredChatAndOfflineNotice() async throws {
    try await renderChatSnapshot(dark: false, width: 560, height: 480, filename: "empty-filtered.png") { model in
        model.snapshot?.messages = []
        model.openSearch()
        model.searchAttachmentsOnly = true
    }
    try await renderChatSnapshot(dark: true, width: 560, height: 480, filename: "offline-notice.png") { model in
        model.status = .disconnected
        model.notice = "Connection lost. Your draft is saved on this Mac."
        model.draft = "I’ll send this later."
        model.draftAttachments = [PendingAttachment(localURL: URL(fileURLWithPath: "/tmp/Notes.txt"))]
    }
}

@Test @MainActor func onlyBlackAppIconShips() throws {
    let icons = try #require(Bundle.main.urls(forResourcesWithExtension: "icns", subdirectory: nil))
    #expect(icons.map(\.lastPathComponent) == ["dotChatMonochrome.icns"])
    let image = try #require(DotChatIcon.image)
    let tiff = try #require(image.tiffRepresentation)
    let bitmap = try #require(NSBitmapImageRep(data: tiff))
    let background = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 4)?.usingColorSpace(.sRGB))
    #expect(background.alphaComponent > 0.95)
    #expect(max(background.redComponent, background.greenComponent, background.blueComponent) < 0.09)
}

@Test @MainActor func narrowChatWithFindAndPrompts() async throws {
    try await renderChatSnapshot(dark: true, width: 400, height: 580, filename: "narrow-prompts.png") { model in
        if let message = model.messages.last { model.toggleSaved(message) }
        model.draft = "/"
    }
    try await renderChatSnapshot(dark: false, width: 400, height: 520, filename: "narrow-find.png") { model in
        let file = AttachmentReference(id: "m", fileID: "m", name: "Meeting notes.pdf", mimeType: "application/pdf")
        let message = Message(id: "match", senderID: "demo-dot", role: .assistant,
                              text: "Our **meeting** is tomorrow.", attachments: [file])
        model.snapshot?.messages = [message]
        model.snapshot?.olderCursor = "more"
        model.toggleSaved(message)
        model.draftAttachments = [PendingAttachment(localURL: URL(fileURLWithPath: "/tmp/Notes for tomorrow.txt"))]
        model.openSearch()
        model.searchText = "meeting"
    }
}

@Test @MainActor func hoverActionsKeepMessageLayoutStable() async throws {
    let model = ChatViewModel(service: MockDotService(), isDemo: true)
    await model.start()
    let examples = Array(model.messages.suffix(2))
    #expect(examples.count == 2)
    func row(_ message: Message, hovering: Bool) -> some View {
        MessageRow(message: message, isSearchResult: false,
                   startsGroup: true, model: model, hovering: hovering)
    }
    for message in examples {
        for width: CGFloat in [360, 660] {
            let normal = NSHostingView(rootView: row(message, hovering: false).frame(width: width))
            let hovered = NSHostingView(rootView: row(message, hovering: true).frame(width: width))
            #expect(hovered.fittingSize == normal.fittingSize)
        }
    }
    for dark in [false, true] {
        let scheme: ColorScheme = dark ? .dark : .light
        let view = VStack(spacing: 16) {
            ForEach(examples) { message in row(message, hovering: true) }
        }
        .padding(20).frame(width: 400)
        .background(ChatPalette.background(scheme))
        .environment(\.colorScheme, scheme)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(130))
        host.layoutSubtreeIfNeeded()
        try writeSnapshot(host, window: window, filename: dark ? "hover-dark.png" : "hover-light.png")
    }
    await model.disconnect()
}

@Test @MainActor func renderFoldedReplies() async throws {
    for width: CGFloat in [400, 700] {
        try await renderChatSnapshot(dark: width == 400, width: width, height: 520,
                                     filename: "replies-\(Int(width)).png") { model in
            let parent = Message(id: "original", senderID: "demo-dot", role: .assistant,
                                 text: "How do you handle retries?")
            var answer = Message(id: "reply", senderID: "demo-user", role: .user, text: "I cap the delay at 30 seconds.")
            answer.reply = ReplyReference(parent: parent)
            model.snapshot?.messages = [parent, answer]
            model.startReply(parent)
            model.draft = "Here’s the retry logic."
        }
    }
}

@Test @MainActor func renderCodeReplyDraft() async throws {
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("Backoff.swift")
    try Data("func delay(_ retry: Int) -> Int {\n    min(30, 1 << retry)\n}\n".utf8).write(to: file)
    for width: CGFloat in [400, 700] {
        try await renderChatSnapshot(dark: width == 400, width: width, height: 610,
                                     filename: "code-reply-\(Int(width)).png") { model in
            let parent = Message(id: "original", senderID: "demo-dot", role: .assistant,
                                 text: "How do you handle retries?")
            var answer = Message(id: "reply", senderID: "demo-user", role: .user, text: "I cap the delay at 30 seconds.")
            answer.reply = ReplyReference(parent: parent)
            model.snapshot?.messages = [parent, answer]
            model.startReply(parent)
            model.draftAttachments = [PendingAttachment(id: UUID(), localURL: file)]
            model.draft = "Here’s the retry logic."
        }
    }
}
