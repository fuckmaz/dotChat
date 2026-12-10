import Foundation

public enum MessageReconciler {
    /// Keep tombstones so a delayed older page cannot resurrect a deleted message.
    public static func merge(existing: [Message], incoming: [Message]) -> [Message] {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: newest)
        for message in incoming {
            if let previous = byID[message.id], previous.updatedAt > message.updatedAt { continue }
            // A confirmed server message replaces an optimistic copy of this publication.
            if message.delivery == .sent, let requestID = message.requestID {
                byID = byID.filter { key, value in
                    key == message.id || value.requestID != requestID || value.delivery == .sent
                }
            }
            byID[message.id] = message
        }
        return byID.values.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }

    public static func apply(_ incoming: [Message], to snapshot: inout ConversationSnapshot) {
        snapshot.messages = merge(existing: snapshot.messages, incoming: incoming)
        let acknowledged = Set(incoming.filter { $0.role == .user && $0.delivery == .sent }.compactMap(\.requestID))
        snapshot.pendingSends.removeAll { acknowledged.contains($0.id) }
    }

    public static func visibleMessages(in snapshot: ConversationSnapshot) -> [Message] {
        let acknowledged = Set(snapshot.messages.filter { $0.delivery == .sent }.compactMap(\.requestID))
        let optimistic = snapshot.pendingSends.filter { !acknowledged.contains($0.id) }
            .map { $0.message(senderID: snapshot.session.user.id) }
        return merge(existing: snapshot.messages, incoming: optimistic).filter { $0.deletedAt == nil }
    }

    private static func newest(_ left: Message, _ right: Message) -> Message {
        left.updatedAt > right.updatedAt ? left : right
    }
}
