import AppKit
import DotChatCore
import SwiftUI
import Testing
@testable import dotChat

@Suite @MainActor struct WorkflowTests {
    @Test func foldedReplyRoundTrip() async throws {
        let cache = try ConversationCache.make(inMemory: true)
        let service = MockDotService()
        let model = ChatViewModel(service: service, isDemo: true, cache: cache)
        await model.start()
        let parent = try #require(model.messages.first)
        model.draft = "Try this"
        model.startReply(parent)
        #expect(model.draft == "Try this")
        model.cancelReply()
        #expect(model.draft == "Try this" && model.replyTarget == nil)
        model.startReply(parent)
        await model.disconnect()
        await model.connect()
        #expect(model.replyTarget?.parentID == parent.id)
        model.send()
        for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(20)) }
        let reply = try #require(model.messages.first { $0.requestID != nil && $0.role == .user })
        #expect(reply.text == "Try this")
        #expect(reply.reply?.parentID == parent.id)
        #expect(model.replies(to: parent.id).count == 1)
        let page = try await service.history(before: nil)
        #expect(page.messages.first { $0.id == reply.id }?.text == "> " + parent.text + "\n\nTry this")
        await model.refresh()
        #expect(model.replies(to: parent.id).first?.text == "Try this")
        model.toggleSaved(reply)
        await model.disconnect()
        let reopened = ChatViewModel(service: service, isDemo: true, cache: cache)
        await reopened.start()
        #expect(reopened.replyTarget == nil)
        #expect(reopened.replies(to: parent.id) == [reply])
        #expect(reopened.savedMessages == [reply])
        await reopened.disconnect()
    }

    @Test func retryLinksOnlyMatchingRequestAndPreservesQuotes() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let parent = try #require(model.messages.first)
        model.startReply(parent)
        let reference = try #require(model.replyTarget)
        let text = "> " + parent.text + "\n\nMy own quotation"
        let pending = PendingSend(text: text, delivery: .uncertain, reply: reference)
        model.cancelReply()
        model.snapshot?.pendingSends = [pending]
        model.retry(pending.id)
        for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(20)) }
        let sent = try #require(model.replies(to: parent.id).first)
        #expect(sent.delivery == .sent && sent.text == text)
        var snapshot = try #require(model.snapshot)
        var raw = Message(id: sent.id, senderID: sent.senderID, role: .user, text: pending.wireText,
                          requestID: pending.id)
        raw.reactions = ["demo-dot": "❤️"]
        var unrelated = raw
        unrelated.id = "unrelated"
        unrelated.requestID = UUID()
        MessageReconciler.apply([raw, unrelated], to: &snapshot)
        #expect(snapshot.messages.first(where: { $0.id == raw.id })?.text == text)
        #expect(snapshot.messages.first(where: { $0.id == unrelated.id }) == unrelated)
        raw.text = "> Different quote\n\nBody"
        MessageReconciler.apply([raw], to: &snapshot)
        #expect(snapshot.messages.first(where: { $0.id == raw.id })?.text == raw.text)
        await model.disconnect()
    }

    @Test func attachmentTargetAndMissingOriginal() async throws {
        let model = ChatViewModel(isDemo: true)
        await model.start()
        let parent = Message(id: "file", senderID: "demo-dot", role: .assistant, text: "",
                             attachments: [AttachmentReference(id: "f", name: "Retry.swift")])
        model.snapshot?.messages = [parent]
        model.startReply(parent)
        let target = try #require(model.replyTarget)
        #expect(target.excerpt == "Retry.swift")
        #expect(!model.canSend)
        model.jumpToOriginal(target)
        #expect(model.messageJump?.id == parent.id)
        model.messageJump = nil
        model.snapshot?.messages = []
        model.jumpToOriginal(target)
        #expect(model.messageJump == nil && model.notice != nil)
        #expect(model.replyTarget == target)
        await model.disconnect()
        #expect(model.replyTarget == nil)
    }

    @Test func replyRowsHaveCompactStableHeights() async throws {
        let model = ChatViewModel(isDemo: true)
        await model.start()
        let parent = try #require(model.messages.first)
        model.startReply(parent)
        let reference = try #require(model.replyTarget)
        for width: CGFloat in [360, 660] {
            func height(_ message: Message, hovering: Bool = false) -> CGFloat {
                let row = MessageRow(message: message, isSearchResult: false, startsGroup: true,
                                     model: model, hovering: hovering).frame(width: width)
                return NSHostingView(rootView: row).fittingSize.height
            }
            model.snapshot?.messages = [parent]
            let original = height(parent)
            var child = Message(id: "child", senderID: "demo-user", role: .user, text: "OK")
            let ordinary = height(child)
            child.reply = reference
            model.snapshot?.messages.append(child)
            #expect(height(child) > ordinary && height(child) <= ordinary + 26)
            #expect(height(parent) > original && height(parent) <= original + 26)
            #expect(height(child, hovering: true) == height(child))
            #expect(height(parent, hovering: true) == height(parent))
        }
        await model.disconnect()
    }

    @Test func draftOnlyCacheRestoresAndClearsReply() async throws {
        let cache = try ConversationCache.make(inMemory: true)
        let session = MockDotService.session
        var snapshot = ConversationSnapshot(session: session, draft: "Keep me")
        try await cache.save(snapshot)
        let parent = Message(id: "a", senderID: session.dot.id, role: .assistant,
                             text: "Title\n" + String(repeating: "line ", count: 40))
        let target = try #require(ReplyReference(parent: parent))
        #expect(target.excerpt.count <= 140 && !target.excerpt.contains("\n"))
        snapshot.draftReply = target
        try await cache.saveDraft(snapshot)
        let recovered = try await cache.load(for: session.conversationKey)
        #expect(recovered?.draftReply == target)
        snapshot.draftReply = nil
        try await cache.saveDraft(snapshot)
        let cancelled = try await cache.load(for: session.conversationKey)
        #expect(cancelled?.draftReply == nil && cancelled?.draft == "Keep me")
    }

    @Test func editingFailedReplyKeepsContextAndBodySeparate() async throws {
        let model = ChatViewModel(isDemo: true)
        await model.start()
        let parent = try #require(model.messages.first)
        let reference = try #require(ReplyReference(parent: parent))
        let pending = PendingSend(text: "Try again", delivery: .failed, reply: reference)
        model.snapshot?.pendingSends = [pending]
        let failed = try #require(model.replies(to: parent.id).first)
        model.startReply(failed)
        #expect(model.replyTarget == nil)
        model.openSearch()
        model.presentedThread = parent
        let priorFocus = model.focusRequest
        model.editFailed(pending.id)
        #expect(model.presentedThread == nil)
        #expect(!model.showingSearch && model.focusRequest != priorFocus)
        #expect(model.draft == pending.text && model.replyTarget == reference)
        #expect(model.replies(to: parent.id).isEmpty)
        await model.disconnect()
    }
}
