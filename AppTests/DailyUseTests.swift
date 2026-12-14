import AppKit
import Foundation
import Testing
import DotChatCore
@testable import dotChat

@Test func replacingDownloadKeepsOriginalIfStagingFails() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appendingPathComponent("source.txt")
    let destination = directory.appendingPathComponent("saved.txt")
    try Data("original".utf8).write(to: destination)
    await #expect(throws: (any Error).self) {
        try await ChatViewModel.writeDownload(from: source, to: destination)
    }
    #expect(try String(contentsOf: destination, encoding: .utf8) == "original")
    try Data("replacement".utf8).write(to: source)
    try await ChatViewModel.writeDownload(from: source, to: destination)
    #expect(try String(contentsOf: destination, encoding: .utf8) == "replacement")
    let newFile = directory.appendingPathComponent("new.txt")
    try await ChatViewModel.writeDownload(from: source, to: newFile)
    #expect(try String(contentsOf: newFile, encoding: .utf8) == "replacement")
}

@Test @MainActor func reconnectUnblocksOlderHistoryAndKeepsDraft() async throws {
    let service = PagingService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.draft = "A thought to keep"
    let oldPage = Task { await model.loadOlder() }
    for _ in 0..<50 where await !service.isWaiting { try await Task.sleep(for: .milliseconds(10)) }
    #expect(await service.isWaiting)
    #expect(model.isLoadingOlder)
    await model.connect()
    #expect(!model.isLoadingOlder)
    #expect(model.draft == "A thought to keep")
    await service.finishOldLoad()
    _ = await oldPage.value
    #expect(!model.messages.contains { $0.id == "stale" })
    await model.loadOlder()
    #expect(model.messages.contains { $0.id == "older" })
    await model.disconnect()
}

@Test @MainActor func earlierSearchCombinesDateAndAttachmentFilters() async throws {
    let service = PagingService()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.openSearch()
    model.searchText = "notes"
    model.searchAttachmentsOnly = true
    let day = service.day
    model.searchDate = day
    #expect(model.searchResultIDs.isEmpty)
    await service.finishOldLoad()
    model.searchEarlierHistory()
    await model.earlierSearchTask?.value
    #expect(model.searchResultIDs == ["older"])
    #expect(model.messages.map(\.id) == ["older", "recent"])
    #expect(model.snapshot?.olderCursor == nil)
    model.toggleSaved(try #require(model.messages.first))
    #expect(model.savedIDs == ["older"])
    model.jumpToMessage("older")
    #expect(!model.showingSearch)
    #expect(model.messageJump?.id == "older")
    model.draft = "Existing draft"
    model.startReply(try #require(model.messages.first))
    #expect(model.draft == "Existing draft")
    #expect(model.replyTarget?.parentID == "older")
    await model.disconnect()
    #expect(model.savedIDs.isEmpty)
    #expect(model.messageJump == nil)
}

@Test @MainActor func attachmentPromiseCopiesToRequestedDestinationAndProtectsExistingFile() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appendingPathComponent("source.txt")
    try Data("Actual attachment".utf8).write(to: source)
    let service = PagingService(downloadSource: source)
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    let attachment = AttachmentReference(id: "file", fileID: "file", name: "../Notes.txt")
    let key = try #require(model.session?.conversationKey)
    let provider = AttachmentPromise.makeProvider(for: attachment) { url in
        try await model.exportDraggedAttachment(attachment, to: url, conversation: key)
    }
    let writer = try #require(provider.delegate)
    let name = writer.filePromiseProvider(provider, fileNameForType: provider.fileType)
    #expect(name == "_Notes.txt")
    let destination = directory.appendingPathComponent(name)
    let result: (any Error)? = await withCheckedContinuation { continuation in
        writer.filePromiseProvider(provider, writePromiseTo: destination) { continuation.resume(returning: $0) }
    }
    #expect(result == nil)
    #expect(try String(contentsOf: destination, encoding: .utf8) == "Actual attachment")
    try Data("Keep this file".utf8).write(to: destination)
    await #expect(throws: (any Error).self) {
        try await model.exportDraggedAttachment(attachment, to: destination, conversation: key)
    }
    #expect(try String(contentsOf: destination, encoding: .utf8) == "Keep this file")
    #expect(await service.downloadCount == 1)
    await model.disconnect()
}

private actor PagingService: DotService {
    let day = Date(timeIntervalSince1970: 1_700_000_000)
    let downloadSource: URL?
    var downloadCount = 0
    init(downloadSource: URL? = nil) { self.downloadSource = downloadSource }

    var shouldWait = true
    var oldPage: CheckedContinuation<MessagePage, Never>?
    var isWaiting: Bool { oldPage != nil }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    func history(before: String?) async throws -> MessagePage {
        if before == nil {
            return MessagePage(messages: [
                Message(id: "recent", senderID: "demo-user", role: .user, text: "notes", createdAt: day.addingTimeInterval(86_400))
            ], olderCursor: "earlier")
        }
        if shouldWait {
            shouldWait = false
            return await withCheckedContinuation { oldPage = $0 }
        }
        return MessagePage(messages: [
            Message(id: "older", senderID: "demo-dot", role: .assistant, text: "Here it is",
                attachments: [AttachmentReference(id: "file", name: "notes.pdf")], createdAt: day)
        ])
    }
    func finishOldLoad() {
        shouldWait = false
        oldPage?.resume(returning: MessagePage(messages: [
            Message(id: "stale", senderID: "demo-user", role: .user, text: "Stale result", createdAt: day)
        ]))
        oldPage = nil
    }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message { throw DotChatError.notConnected }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment { throw DotChatError.notConnected }
    func download(_ attachment: AttachmentReference) async throws -> URL {
        downloadCount += 1
        guard let downloadSource else { throw DotChatError.notConnected }
        return downloadSource
    }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { _ in } }
    func disconnect() async {}
}
