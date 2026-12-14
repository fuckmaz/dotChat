import Foundation
import Testing
@testable import DotChatCore

@Test func demoShowsOneReactionFromMerlinOnAnOutgoingMessage() async throws {
    let service = MockDotService()
    let session = try await service.connect()
    let history = try await service.history(before: nil)
    #expect(session.dot.displayName == "Merlin")
    let reacted = history.messages.filter { !$0.reactions.isEmpty }
    #expect(reacted.count == 1)
    let message = try #require(reacted.first)
    #expect(message.senderID == session.user.id)
    #expect(message.reactions == [session.dot.id: "❤️"])
    await service.disconnect()
}

@Test func preReactionCacheMessagesStillDecode() throws {
    let message = Message(id: "old", senderID: "viewer", role: .user, text: "Saved draft history")
    let encoded = try JSONEncoder().encode(message)
    var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    json.removeValue(forKey: "reactions")
    let decoded = try JSONDecoder().decode(Message.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(decoded.text == message.text)
    #expect(decoded.reactions.isEmpty)
}

@Test func reactionReplacementAndRemovalDoNotRequireBodyTimestampChanges() {
    let original = Message(id: "message", senderID: "viewer", role: .user, text: "Hello")
    var reacted = original
    reacted.reactions = ["dot-member": "❤️"]
    var changed = original
    changed.reactions = ["dot-member": "👍🏽"]
    let added = MessageReconciler.merge(existing: [original], incoming: [reacted])
    let replaced = MessageReconciler.merge(existing: added, incoming: [changed])
    let removed = MessageReconciler.merge(existing: replaced, incoming: [original])
    #expect(added.first?.reactions == reacted.reactions)
    #expect(replaced.first?.reactions == changed.reactions)
    #expect(removed.first?.reactions.isEmpty == true)
    #expect(removed.first?.text == "Hello")
}

@Test func reactionBadgesGroupMatchingEmojiAndKeepParticipantIdentity() {
    let message = Message(id: "message", senderID: "viewer", role: .user, text: "Hello",
                          reactions: ["dot-member": "❤️", "viewer": "❤️", "other": "👍🏽"])
    let heart = message.reactionSummaries.first { $0.emoji == "❤️" }
    #expect(message.reactionSummaries.count == 2)
    #expect(heart?.count == 2)
    #expect(heart?.participantIDs == ["dot-member", "viewer"])
}

@Test func cachedReactionsSurviveReload() async throws {
    let cache = try ConversationCache.make(inMemory: true)
    let message = Message(id: "reacted", senderID: "demo-user", role: .user, text: "Saved",
                          reactions: ["demo-dot-member": "👨‍👩‍👧‍👦"])
    let snapshot = ConversationSnapshot(session: MockDotService.session, messages: [message])
    try await cache.save(snapshot)
    let restored = try await cache.load(for: snapshot.session.conversationKey)
    #expect(restored?.messages.first?.reactions == message.reactions)
}
