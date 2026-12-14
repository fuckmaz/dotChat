import AppKit
import DotChatCore
import SwiftUI
import Testing
@testable import dotChat

private actor HistoryFixture: DotService {
    private var count = 20
    private let origin: Date
    private let spacing: TimeInterval
    init(origin: Date = Date(timeIntervalSince1970: 0), spacing: TimeInterval = 1) {
        self.origin = origin
        self.spacing = spacing
    }
    private var failCursor: String?
    private var offline = false
    private(set) var submissions = 0
    private var eventsContinuation: AsyncStream<DotEvent>.Continuation?
    func change(total: Int, failAt: String? = nil, offline: Bool = false) {
        count = total
        failCursor = failAt
        self.offline = offline
    }
    func emitNewest() { eventsContinuation?.yield(.message(reply(count))) }
    func connect() async throws -> DotSession { MockDotService.session }
    func refreshProfile() async throws -> DotSession { MockDotService.session }
    private func reply(_ index: Int) -> Message {
        Message(id: String(index), senderID: "demo-dot", role: .assistant, text: "Reply \(index)",
                createdAt: origin.addingTimeInterval(Double(index) * spacing))
    }
    func history(before: String?) async throws -> MessagePage {
        if offline || (before != nil && before == failCursor) { throw DotChatError.transport("offline") }
        let last = before.flatMap(Int.init).map { $0 - 1 } ?? count
        guard last > 0 else { return MessagePage(messages: []) }
        let first = max(1, last - 19)
        return MessagePage(messages: (first...last).map(reply), olderCursor: first == 1 ? nil : String(first))
    }
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message {
        submissions += 1
        throw DotChatError.notConnected
    }
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment {
        throw DotChatError.notConnected
    }
    func download(_ attachment: AttachmentReference) async throws -> URL { throw DotChatError.notConnected }
    func events() async -> AsyncStream<DotEvent> { AsyncStream { eventsContinuation = $0 } }
    func disconnect() async { eventsContinuation?.finish() }
}

@Test @MainActor func catchUpBridgesEveryPageAndAdvancesUnread() async throws {
    let service = HistoryFixture()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.isNearBottom = false
    await service.change(total: 45)
    await model.refresh()
    #expect(model.messages.map(\.id) == (1...45).map(String.init))
    #expect(model.firstUnreadID == "21")
    model.jumpToMessage("21")
    #expect(model.firstUnreadID == nil)
    #expect(!model.hasNewMessages)
    await service.change(total: 46)
    await model.refresh()
    #expect(model.firstUnreadID == "46")
    await model.disconnect()
}

@Test @MainActor func interruptedCatchUpKeepsCheckpointEvenWithLiveReply() async throws {
    let service = HistoryFixture()
    await service.change(total: 35)
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.isNearBottom = false
    await service.change(total: 100, failAt: "81")
    await service.emitNewest()
    for _ in 0..<50 where model.messages.last?.id != "100" { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.messages.last?.id == "100")
    await model.refresh()
    #expect(model.snapshot?.syncedThroughID == "35")
    #expect(model.snapshot?.olderCursor == "16")
    await service.change(total: 100)
    await model.connect()
    #expect(model.firstUnreadID == "36")
    #expect(model.messages.map(\.id) == (16...100).map(String.init))
    #expect(model.snapshot?.olderCursor == "16")
    #expect(await model.loadOlder())
    #expect(model.messages.count == 100)
    await model.disconnect()
}

@Test @MainActor func failedRetryCheckPreservesUncertaintyAndDoesNotSubmit() async throws {
    let service = HistoryFixture()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    let pending = PendingSend(text: "Uncertain", delivery: .uncertain)
    model.snapshot?.pendingSends = [pending]
    await service.change(total: 20, offline: true)
    model.retry(pending.id)
    for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!model.isSending)
    #expect(model.snapshot?.pendingSends == [pending])
    #expect(await service.submissions == 0)
    await model.disconnect()
}

@Test @MainActor func legacySavedMessagesSurviveClearAndColdLaunch() async throws {
    let suite = "dotChat-bookmark-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let key = MockDotService.session.conversationKey
    defaults.set(["1"], forKey: "savedMessages." + key.storageKey)
    let cache = try ConversationCache.make(inMemory: true)
    let service = HistoryFixture()
    let model = ChatViewModel(service: service, cache: cache, defaults: defaults)
    await model.connect()
    #expect(model.savedMessages.map(\.id) == ["1"])
    model.toggleSaved(model.messages[1])
    await model.clearLocalCache()
    #expect(model.savedMessages.map(\.id) == ["2", "1"])
    await model.disconnect()
    await service.change(total: 45)
    let reopened = ChatViewModel(service: service, cache: cache, defaults: defaults)
    await reopened.connect()
    #expect(!reopened.messages.contains { $0.id == "1" })
    #expect(reopened.savedMessages.map(\.text) == ["Reply 2", "Reply 1"])
    reopened.toggleSaved(try #require(reopened.savedMessages.last))
    #expect(reopened.savedIDs == ["2"])
    await reopened.disconnect()
}

@Test @MainActor func firstFindRequestTakesEditorFocusAndCannotPublish() async throws {
    let model = ChatViewModel(isDemo: true)
    await model.start()
    model.snapshot?.messages = ["Focus mode", "An unrelated note", "Keep focus here"].enumerated().map { index, text in
        Message(id: "find-\(index)", senderID: "demo-dot", role: .assistant, text: text)
    }
    model.draft = "Keep this draft"
    let host = NSHostingController(rootView: ChatView(model: model))
    let window = NSWindow(contentViewController: host)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    func settle() async throws {
        for _ in 0..<10 {
            host.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(15))
        }
    }
    try await settle()
    #expect(window.firstResponder is ComposerTextView)
    model.openSearch()
    // No yield between the menu command and the first keystroke.
    let editor = try #require(window.firstResponder as? NSTextView)
    #expect(model.searchField?.currentEditor() === editor)
    editor.insertText("focus", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await settle()
    #expect(model.searchText == "focus")
    #expect(model.searchResultIDs.count == 2)
    model.send()
    #expect(model.draft == "Keep this draft")
    #expect(!model.isSending)
    model.closeSearch()
    try await settle()
    #expect(window.firstResponder is ComposerTextView)
    await model.disconnect()
}

@Test @MainActor func matchingLivePageAdvancesCheckpointAndInvalidatesCachedSearch() async throws {
    let service = HistoryFixture()
    let model = ChatViewModel(service: service, isDemo: true)
    await model.connect()
    model.openSearch()
    model.searchText = "Reply 21"
    #expect(model.searchResultIDs.isEmpty)
    await service.change(total: 21)
    await service.emitNewest()
    for _ in 0..<50 where model.messages.last?.id != "21" { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.searchResultIDs == ["21"])
    #expect(model.snapshot?.syncedThroughID == "20")
    await model.refresh()
    #expect(model.snapshot?.syncedThroughID == "21")
    #expect(model.messages.count == 21)
    await model.disconnect()
}

@Test @MainActor func scrollUpLoadsOneEarlierPageAndKeepsTheReaderInHistory() async throws {
    let service = HistoryFixture()
    await service.change(total: 45)
    let model = ChatViewModel(service: service, isDemo: true)
    await model.start()
    let host = NSHostingController(rootView: ChatView(model: model).environment(\.opaqueChatControls, true))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 480),
                          styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentViewController = host
    window.displayIfNeeded()
    try await Task.sleep(for: .milliseconds(500))
    func scrollViews(in view: NSView) -> [NSScrollView] {
        let own = (view as? NSScrollView).map { [$0] } ?? []
        return own + view.subviews.flatMap { scrollViews(in: $0) }
    }
    let scroll = try #require(scrollViews(in: host.view).max { $0.frame.height < $1.frame.height })
    #expect(model.messages.count == 20)
    for count in [40, 45] {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                         wheel1: 3000, wheel2: 0, wheel3: 0))
        scroll.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
        try await Task.sleep(for: .milliseconds(580))
        #expect(model.messages.count == count)
        #expect(!model.isNearBottom)
        let expectedPosition: ClosedRange<CGFloat> = count == 40 ? 850...1550 : 150...470
        #expect(expectedPosition.contains(scroll.documentVisibleRect.minY))
    }
    #expect(!model.canPageHistory)
    await model.disconnect()
}

@MainActor struct HistoryRangeTests {
    @Test func rangePersistsAndUsesCalendarMonths() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = try ConversationCache.make(inMemory: true)
        let model = ChatViewModel(service: HistoryFixture(), cache: cache, defaults: defaults)
        #expect(model.historyRange == .forever)
        model.historyRange = .month
        let restored = ChatViewModel(service: HistoryFixture(), cache: cache, defaults: defaults)
        #expect(restored.historyRange == .month)
        let calendar = Calendar(identifier: .gregorian)
        let end = try #require(calendar.date(from: DateComponents(year: 2024, month: 3, day: 31)))
        let leap = calendar.date(from: DateComponents(year: 2024, month: 2, day: 29))
        #expect(restored.historyRange.cutoff(relativeTo: end, calendar: calendar) == leap)
        #expect(ChatViewModel(isDemo: true, defaults: defaults).historyRange == .forever)
    }

    @Test func rangeKeepsPendingBookmarksAndDrafts() async throws {
        let model = ChatViewModel(service: HistoryFixture(), isDemo: true)
        await model.connect()
        let old = try #require(model.messages.first)
        model.toggleSaved(old)
        model.startReply(old)
        model.draft = "keep this"
        model.snapshot?.pendingSends = [PendingSend(text: "unsent", createdAt: old.createdAt, delivery: .failed)]
        model.showingSearch = true
        model.searchText = "Reply"
        #expect(model.searchResultIDs.count == 20)
        model.historyRange = .day
        #expect(model.messages.map(\.text) == ["unsent"])
        #expect(model.searchResultIDs.isEmpty)
        #expect(model.draft == "keep this")
        #expect(model.replyTarget?.parentID == old.id)
        #expect(model.savedMessages == [old])
        model.historyRange = .forever
        #expect(model.messages.count == 21)
        #expect(model.searchResultIDs.count == 20)
    }

    @Test func searchAndPagingStopAtBoundaryAndResume() async throws {
        let service = HistoryFixture(origin: Date.now.addingTimeInterval(-100 * 3600), spacing: 3600)
        await service.change(total: 100)
        let model = ChatViewModel(service: service, isDemo: true)
        model.historyRange = .day
        await model.connect()
        model.showingSearch = true
        model.searchText = "Reply"
        model.searchEarlierHistory()
        await model.earlierSearchTask?.value
        #expect(model.messages.count == 24)
        #expect(model.snapshot?.olderCursor == "61")
        #expect(model.reachedHistoryLimit)
        #expect(!model.canPageHistory)
        #expect(await model.loadOlder() == false)
        model.updateHistoryCutoff(now: .now.addingTimeInterval(3600))
        #expect(model.searchResultIDs.count == 23)
        model.historyRange = .week
        #expect(model.messages.count == 40)
        #expect(await model.loadOlder())
        #expect(model.messages.count == 60)
    }

    @Test func limitedCatchupResumesAcrossRestartWithoutShowingAGap() async throws {
        let service = HistoryFixture(origin: Date.now.addingTimeInterval(-100 * 3600), spacing: 3600)
        let model = ChatViewModel(service: service, isDemo: true)
        await model.connect()
        model.historyRange = .day
        await service.change(total: 100, failAt: "61")
        await model.refresh()
        #expect(model.messages.count == 24)
        let data = try JSONEncoder().encode(model.snapshot)
        let restored = ChatViewModel(service: service, isDemo: true)
        restored.snapshot = try JSONDecoder().decode(ConversationSnapshot.self, from: data)
        #expect(restored.messages.first?.id == "61")
        await service.change(total: 100)
        for _ in 0..<3 { try #require(await restored.loadOlder()) }
        #expect(!restored.hasEarlierHistory)
        #expect(restored.messages.map(\.id) == (1...100).map(String.init))
    }
}
