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

import AppKit
import SwiftUI

@Test @MainActor func renderNativeChatLightAppearance() async throws {
    try await renderChatSnapshot(dark: false)
}

@Test @MainActor func renderNativeChatDarkAppearance() async throws {
    try await renderChatSnapshot(dark: true)
}

@Test @MainActor func renderNativeActivityAtMinimumWidth() async throws {
    try await renderChatSnapshot(dark: true, width: 560,
        activity: DotActivity(kind: .tools, text: "Searching the web…", emoji: "🔎"), filename: "dark-activity-560.png")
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
private func renderChatSnapshot(dark: Bool, width: CGFloat = 820, activity: DotActivity? = nil, filename: String? = nil) async throws {
    let model = ChatViewModel(service: MockDotService(), isDemo: true)
    await model.start()
    model.inlineActivity = activity
    let view = ChatView(model: model).environment(\.colorScheme, dark ? .dark : .light)
    let host = NSHostingController(rootView: view)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 720),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.isReleasedWhenClosed = false
    window.title = "dotChat — Demo"
    window.contentViewController = host
    host.view.frame = NSRect(x: 0, y: 0, width: width, height: 720)
    host.view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(500))
    host.view.layoutSubtreeIfNeeded()
    let captureView = window.contentView?.superview ?? host.view
    captureView.layoutSubtreeIfNeeded()
    let bitmap = try #require(captureView.bitmapImageRepForCachingDisplay(in: captureView.bounds))
    window.appearance?.performAsCurrentDrawingAppearance {
        captureView.cacheDisplay(in: captureView.bounds, to: bitmap)
    }
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let directory = project.appendingPathComponent("artifacts/screenshots", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: directory.appendingPathComponent(filename ?? (dark ? "dark.png" : "light.png")), options: .atomic)
    #expect(bitmap.pixelsWide >= Int(width))
    #expect(data.count > 10_000)
    await model.disconnect()
    window.close()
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
