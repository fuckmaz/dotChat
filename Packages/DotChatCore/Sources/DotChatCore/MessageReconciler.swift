import Foundation

public enum MessageReconciler {
    /// Keep tombstones so a delayed older page cannot resurrect a deleted message.
    public static func merge(existing: [Message], incoming: [Message]) -> [Message] {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: newest)
        byID.merge(incoming.lazy.map { ($0.id, $0) }, uniquingKeysWith: newest)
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

    // Acknowledgments and later history pages may contain a bare file_id.
    // Only recover metadata for the exact file in this conversation.
    private static func restoringFileMetadata(_ updates: [Message], in snapshot: ConversationSnapshot) -> [Message] {
        let ids = Set(updates.flatMap(\.attachments).compactMap(\.fileID))
        guard !ids.isEmpty else { return updates }
        var known: [String: AttachmentReference] = [:]
        for message in snapshot.messages {
            for file in message.attachments {
                if let id = file.fileID, ids.contains(id) { known[id] = file }
            }
        }
        for pending in snapshot.pendingSends {
            for file in pending.attachments.compactMap(\.uploaded) where ids.contains(file.id) {
                known[file.id] = file.reference
            }
        }
        guard !known.isEmpty else { return updates }
        return updates.map { message in
            var result = message
            result.attachments = message.attachments.map { file in
                guard let id = file.fileID, let previous = known[id] else { return file }
                var restored = file
                if file.name == "Attachment" || file.name.isEmpty { restored.name = previous.name }
                if file.mimeType == nil {
                    restored.mimeType = previous.mimeType
                    restored.kind = previous.kind
                }
                restored.byteCount = file.byteCount ?? previous.byteCount
                return restored
            }
            return result
        }
    }

    public static func apply(_ updates: [Message], to snapshot: inout ConversationSnapshot) {
        // The acknowledgment can arrive over the event stream, from send, or during retry.
        // Subsequent refreshes match by server message ID in merge.
        let incoming = restoringFileMetadata(updates, in: snapshot).map { message in
            guard message.role == .user else { return message }
            let pending = snapshot.pendingSends.first { $0.id == message.requestID }
            return message.restoringReply(pending?.reply ?? snapshot.bookmarks?[message.id]?.reply)
        }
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
                guard let old = saved[message.id] else { continue }
                let winner = newest(old, message)
                saved[message.id] = winner.deletedAt == nil ? winner : nil
            }
            snapshot.bookmarks = saved
        }
        snapshot.pendingSends.removeAll { acknowledged.contains($0.id) }
    }

    public static func visibleMessages(in snapshot: ConversationSnapshot, since cutoff: Date? = nil) -> [Message] {
        func visible(_ message: Message) -> Bool {
            message.deletedAt == nil && (message.delivery != .sent || message.createdAt >= (cutoff ?? .distantPast))
        }
        // Snapshots stored by apply are already ordered and deduplicated.
        if snapshot.pendingSends.isEmpty { return snapshot.messages.filter(visible) }
        let acknowledged = Set(snapshot.messages.filter { $0.role == .user && $0.delivery == .sent }.compactMap(\.requestID))
        let optimistic = snapshot.pendingSends.filter { !acknowledged.contains($0.id) }
            .map { $0.message(senderID: snapshot.session.user.id) }
        return merge(existing: snapshot.messages, incoming: optimistic).filter(visible)
    }

    private static func newest(_ left: Message, _ right: Message) -> Message {
        // A newer event can omit requestID before the POST response establishes
        // the reply link. Keep only the context from the older revision.
        if left.updatedAt > right.updatedAt ||
            (left.updatedAt == right.updatedAt && left.deletedAt != nil && right.deletedAt == nil) {
            return left.restoringReply(right.reply)
        }
        return right.restoringReply(left.reply)
    }
}
