import Foundation

public enum MessageReconciler {
    /// Keep tombstones so a delayed older page cannot resurrect a deleted message.
    public static func merge(existing: [Message], incoming: [Message]) -> [Message] {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: newest)
        for message in incoming {
            if let previous = byID[message.id],
               previous.updatedAt > message.updatedAt ||
               (previous.updatedAt == message.updatedAt && previous.deletedAt != nil && message.deletedAt == nil) { continue }
            byID[message.id] = message
        }
        // Filter optimistic copies once, even when merging many history pages.
        let confirmed = Set(byID.values.compactMap { $0.delivery == .sent && $0.role == .user ? $0.requestID : nil })
        if !confirmed.isEmpty, byID.values.contains(where: { $0.delivery != .sent }) {
            byID = byID.filter { _, value in
                value.delivery == .sent || value.requestID.map(confirmed.contains) != true
            }
        }
        return byID.values.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }

    public static func apply(_ incoming: [Message], to snapshot: inout ConversationSnapshot) {
        if incoming.count == 1, let message = incoming.first, message.delivery == .sent,
           let last = snapshot.messages.last, last.createdAt < message.createdAt,
           !snapshot.messages.contains(where: { $0.id == message.id }) {
            snapshot.messages.append(message)
        } else {
            snapshot.messages = merge(existing: snapshot.messages, incoming: incoming)
        }
        let acknowledged = Set(incoming.filter { $0.role == .user && $0.delivery == .sent }.compactMap(\.requestID))
        if var saved = snapshot.bookmarks, !saved.isEmpty {
            for message in incoming {
                guard let old = saved[message.id], message.updatedAt >= old.updatedAt else { continue }
                saved[message.id] = message.deletedAt == nil ? message : nil
            }
            snapshot.bookmarks = saved
        }
        snapshot.pendingSends.removeAll { acknowledged.contains($0.id) }
    }

    public static func visibleMessages(in snapshot: ConversationSnapshot) -> [Message] {
        // Snapshots stored by apply are already ordered and deduplicated.
        if snapshot.pendingSends.isEmpty { return snapshot.messages.filter { $0.deletedAt == nil } }
        let acknowledged = Set(snapshot.messages.filter { $0.role == .user && $0.delivery == .sent }.compactMap(\.requestID))
        let optimistic = snapshot.pendingSends.filter { !acknowledged.contains($0.id) }
            .map { $0.message(senderID: snapshot.session.user.id) }
        return merge(existing: snapshot.messages, incoming: optimistic).filter { $0.deletedAt == nil }
    }

    private static func newest(_ left: Message, _ right: Message) -> Message {
        left.updatedAt > right.updatedAt ? left : right
    }
}
