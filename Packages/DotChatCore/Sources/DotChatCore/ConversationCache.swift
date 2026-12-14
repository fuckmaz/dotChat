import Foundation
import SwiftData

@Model
final class ConversationRecord {
    @Attribute(.unique) var key: String
    var snapshot: Data
    var updatedAt: Date
    init(key: String, snapshot: Data, updatedAt: Date) {
        self.key = key; self.snapshot = snapshot; self.updatedAt = updatedAt
    }
}

/// The context and its persistent models stay inside this actor. Callers exchange Sendable values.
/// https://developer.apple.com/documentation/swiftdata/modelactor
@ModelActor
public actor ConversationCache {
    public static func make(inMemory: Bool = false, directory: URL? = nil) throws -> ConversationCache {
        let schema = Schema([ConversationRecord.self])
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            let root = try directory ?? FileManager.default.url(for: .applicationSupportDirectory,
                                                               in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("dotChat", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            configuration = ModelConfiguration("dotChat", schema: schema,
                                               url: root.appendingPathComponent("Conversations.store"))
        }
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return ConversationCache(modelContainer: container)
    }

    // A separate row avoids encoding every downloaded message for each
    // typing pause. The prefix cannot collide with a base64 conversation key.
    private struct Draft: Codable {
        let text: String
        let reply: ReplyReference?
        let attachments: [PendingAttachment]
    }

    private func record(_ key: String) throws -> ConversationRecord? {
        try modelContext.fetch(FetchDescriptor<ConversationRecord>(predicate: #Predicate { $0.key == key })).first
    }

    public func saveDraft(_ snapshot: ConversationSnapshot) throws {
        let key = snapshot.session.conversationKey.storageKey
        guard try record(key) != nil else { return try save(snapshot) }
        let draft = Draft(text: snapshot.draft, reply: snapshot.draftReply, attachments: snapshot.draftAttachments)
        try store(JSONEncoder().encode(draft), key: "draft:" + key)
        try modelContext.save()
    }

    public func load(for key: ConversationKey) throws -> ConversationSnapshot? {
        let storageKey = key.storageKey
        let descriptor = FetchDescriptor<ConversationRecord>(predicate: #Predicate { $0.key == storageKey })
        guard let record = try modelContext.fetch(descriptor).first else { return nil }
        var snapshot = try JSONDecoder().decode(ConversationSnapshot.self, from: record.snapshot)
        guard snapshot.session.conversationKey == key else { throw DotChatError.accountChanged }
        if let row = try self.record("draft:" + storageKey) {
            let draft = try JSONDecoder().decode(Draft.self, from: row.snapshot)
            snapshot.draft = draft.text
            snapshot.draftReply = draft.reply
            snapshot.draftAttachments = draft.attachments
        }
        // A crash cannot tell us whether the server accepted an in-flight publication.
        for index in snapshot.pendingSends.indices where snapshot.pendingSends[index].delivery == .sending {
            snapshot.pendingSends[index].delivery = .uncertain
        }
        return snapshot
    }

    public func save(_ snapshot: ConversationSnapshot) throws {
        let key = snapshot.session.conversationKey.storageKey
        try store(JSONEncoder().encode(snapshot), key: key)
        if let draft = try record("draft:" + key) { modelContext.delete(draft) }
        try modelContext.save()
    }

    private func store(_ encoded: Data, key: String) throws {
        let descriptor = FetchDescriptor<ConversationRecord>(predicate: #Predicate { $0.key == key })
        if let record = try modelContext.fetch(descriptor).first {
            record.snapshot = encoded; record.updatedAt = .now
        } else {
            modelContext.insert(ConversationRecord(key: key, snapshot: encoded, updatedAt: .now))
        }
    }

    public func clear(for key: ConversationKey) throws {
        let storageKey = key.storageKey
        let draftKey = "draft:" + storageKey
        try modelContext.delete(model: ConversationRecord.self, where: #Predicate { $0.key == storageKey || $0.key == draftKey })
        try modelContext.save()
    }

    public func clearAll() throws {
        try modelContext.delete(model: ConversationRecord.self)
        try modelContext.save()
    }
}
