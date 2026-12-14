import Foundation
import Testing
@testable import DotChatCore

@Test func mergesPagesAndKeepsLatestRevision() {
    let now = Date.now
    let old = Message(id: "1", senderID: "dot", role: .assistant, text: "Old", createdAt: now)
    let changed = Message(id: "1", senderID: "dot", role: .assistant, text: "Updated", createdAt: now,
                          updatedAt: now.addingTimeInterval(1))
    let result = MessageReconciler.merge(existing: [changed], incoming: [old, changed])
    #expect(result.count == 1)
    #expect(result.first?.text == "Updated")
}

@Test func acknowledgementClearsOnlyItsPendingPublication() {
    let request = UUID()
    var snapshot = ConversationSnapshot(session: MockDotService.session,
                                        pendingSends: [PendingSend(id: request, text: "Hello"), PendingSend(text: "Next")])
    let ack = Message(id: "server-1", senderID: snapshot.session.user.id, role: .user, text: "Hello", requestID: request)
    MessageReconciler.apply([ack, ack], to: &snapshot)
    #expect(snapshot.messages.count == 1)
    #expect(snapshot.pendingSends.count == 1)
    #expect(snapshot.pendingSends.first?.text == "Next")
}

@Test func deletedMessageCannotBeRestoredByAnOlderPage() {
    let now = Date.now
    let old = Message(id: "1", senderID: "dot", role: .assistant, text: "Private", createdAt: now)
    var deleted = old
    deleted.updatedAt = now.addingTimeInterval(1)
    deleted.deletedAt = deleted.updatedAt
    var snapshot = ConversationSnapshot(session: MockDotService.session, messages: [deleted])
    MessageReconciler.apply([old], to: &snapshot)
    #expect(MessageReconciler.visibleMessages(in: snapshot).isEmpty)
}

@Test func conversationPartitionsAreUnambiguous() {
    let left = ConversationKey(account: AccountIdentity(accountID: "a|b", userID: "c"), roomID: "d")
    let right = ConversationKey(account: AccountIdentity(accountID: "a", userID: "b|c"), roomID: "d")
    #expect(left.storageKey != right.storageKey)
}

@Test func cacheSeparatesAccountsAndRestoresUncertainDelivery() async throws {
    let cache = try ConversationCache.make(inMemory: true)
    var first = ConversationSnapshot(session: MockDotService.session, draft: "Draft A", pendingSends: [PendingSend(text: "Pending")])
    first.messages = [Message(id: "1", senderID: "demo-user", role: .user, text: "Account A")]
    var otherSession = MockDotService.session
    otherSession.account.accountID = "other-workspace"
    let second = ConversationSnapshot(session: otherSession, draft: "Draft B")
    try await cache.save(first)
    try await cache.save(second)
    let restored = try await cache.load(for: first.session.conversationKey)
    let other = try await cache.load(for: second.session.conversationKey)
    #expect(restored?.draft == "Draft A")
    #expect(restored?.pendingSends.first?.delivery == .uncertain)
    #expect(other?.draft == "Draft B")
    try await cache.clear(for: first.session.conversationKey)
    let removed = try await cache.load(for: first.session.conversationKey)
    #expect(removed == nil)
    let retained = try await cache.load(for: second.session.conversationKey)
    #expect(retained?.draft == "Draft B")
}

@Test func mockRetryKeepsServerPublicationIdentity() async throws {
    let service = MockDotService()
    _ = try await service.connect()
    let request = UUID()
    let first = try await service.send(text: "Hello", attachments: [], requestID: request)
    let retry = try await service.send(text: "Hello", attachments: [], requestID: request)
    #expect(first.id == retry.id)
    await service.disconnect()
}

@Test func restoredPendingSendDoesNotDuplicateAnAcknowledgedMessage() {
    let request = UUID()
    let ack = Message(id: "server-1", senderID: "demo-user", role: .user, text: "Hello", requestID: request)
    let snapshot = ConversationSnapshot(session: MockDotService.session, messages: [ack],
                                        pendingSends: [PendingSend(id: request, text: "Hello")])
    let visible = MessageReconciler.visibleMessages(in: snapshot)
    #expect(visible.count == 1)
    #expect(visible.first?.id == "server-1")
}

@Test func draftOnlyWritesPreserveHistoryAndCannotResurrectSentText() async throws {
    let cache = try ConversationCache.make(inMemory: true)
    var snapshot = ConversationSnapshot(session: MockDotService.session)
    let key = snapshot.session.conversationKey
    let message = Message(id: "1", senderID: "demo-dot", role: .assistant, text: "Saved")
    snapshot.messages = [message]
    snapshot.bookmarks = [message.id: message]
    snapshot.syncedThroughID = message.id
    try await cache.save(snapshot)
    snapshot.draft = "Typing"
    snapshot.messages = []
    try await cache.saveDraft(snapshot)
    let loaded = try await cache.load(for: key)
    #expect(loaded?.messages == [message])
    #expect(loaded?.bookmarks?[message.id] == message)
    #expect(loaded?.syncedThroughID == message.id)
    #expect(loaded?.draft == "Typing")
    snapshot.draft = ""
    try await cache.save(snapshot)
    #expect(try await cache.load(for: key)?.draft == "")
    snapshot.draft = "Must be removed"
    try await cache.saveDraft(snapshot)
    try await cache.clear(for: key)
    #expect(try await cache.load(for: key) == nil)
}

@Test func bookmarkCopiesFollowEditsAndDeletions() {
    var snapshot = ConversationSnapshot(session: MockDotService.session)
    var message = Message(id: "1", senderID: "demo-dot", role: .assistant, text: "Old")
    snapshot.bookmarks = ["1": message]
    message.text = "Changed"
    MessageReconciler.apply([message], to: &snapshot)
    #expect(snapshot.bookmarks?["1"]?.text == "Changed")
    message.deletedAt = .now
    MessageReconciler.apply([message], to: &snapshot)
    #expect(snapshot.bookmarks?.isEmpty == true)
}

@Test func equalTimestampDoesNotResurrectDeletedMessage() {
    var original = Message(id: "old", senderID: "demo-dot", role: .assistant, text: "Removed")
    let stale = original
    original.deletedAt = .now
    var snapshot = ConversationSnapshot(session: MockDotService.session, messages: [original])
    MessageReconciler.apply([stale], to: &snapshot)
    #expect(MessageReconciler.visibleMessages(in: snapshot).isEmpty)
}

@Test(arguments: [true, false])
func replyAcknowledgmentKeepsNewestRevision(ackFirst: Bool) throws {
    let session = MockDotService.session
    let parent = Message(id: "parent", senderID: session.dot.id, role: .assistant, text: "Question")
    let target = try #require(ReplyReference(parent: parent))
    let pending = PendingSend(text: "Answer", reply: target)
    let ack = Message(id: "server", senderID: session.user.id, role: .user, text: pending.wireText,
                      requestID: pending.id)
    var revision = ack
    revision.updatedAt = ack.updatedAt.addingTimeInterval(10)
    revision.requestID = nil
    revision.text = "> Question\n\nEdited answer"
    revision.reactions = [session.dot.id: "❤️"]

    var snapshot = ConversationSnapshot(session: session, pendingSends: [pending])
    MessageReconciler.apply([ackFirst ? ack : revision], to: &snapshot)
    snapshot.bookmarks = [ack.id: try #require(snapshot.messages.first)]
    MessageReconciler.apply([ackFirst ? revision : ack], to: &snapshot)
    var expected = revision
    expected.reply = target
    expected.text = "Edited answer"
    #expect(snapshot.pendingSends.isEmpty)
    #expect(snapshot.messages == [expected])
    #expect(snapshot.bookmarks?[ack.id] == expected)
}

@Test func lateAcknowledgmentLeavesDeletedOrNonUserRevisionUntouched() throws {
    let session = MockDotService.session
    let parent = Message(id: "parent", senderID: session.dot.id, role: .assistant, text: "Question")
    let pending = PendingSend(text: "Answer", reply: try #require(ReplyReference(parent: parent)))
    let ack = Message(id: "server", senderID: session.user.id, role: .user, text: pending.wireText,
                      requestID: pending.id)
    for role in [MessageRole.user, .assistant] {
        var revision = ack
        revision.requestID = nil
        revision.role = role
        revision.updatedAt = ack.updatedAt.addingTimeInterval(10)
        if role == .user { revision.deletedAt = revision.updatedAt }
        var snapshot = ConversationSnapshot(session: session, messages: [revision], pendingSends: [pending])
        MessageReconciler.apply([ack], to: &snapshot)
        #expect(snapshot.messages == [revision])
    }
}
