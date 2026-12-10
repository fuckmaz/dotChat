import Foundation

public struct AccountIdentity: Codable, Hashable, Sendable {
    public var accountID: String
    public var userID: String
    public init(accountID: String, userID: String) {
        self.accountID = accountID
        self.userID = userID
    }
}

public struct UserProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var avatarURL: URL?
    public init(id: String, name: String, avatarURL: URL? = nil) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
    }
}

public struct DotProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var displayName: String
    public var avatarURL: URL?
    public var roomID: String
    public init(id: String, displayName: String, avatarURL: URL? = nil, roomID: String) {
        self.id = id
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.roomID = roomID
    }
}

public struct DotSession: Codable, Hashable, Sendable {
    public var account: AccountIdentity
    public var user: UserProfile
    public var dot: DotProfile
    public init(account: AccountIdentity, user: UserProfile, dot: DotProfile) {
        self.account = account
        self.user = user
        self.dot = dot
    }
    public var conversationKey: ConversationKey { ConversationKey(account: account, roomID: dot.roomID) }
}

public struct ConversationKey: Codable, Hashable, Sendable {
    public var account: AccountIdentity
    public var roomID: String
    public init(account: AccountIdentity, roomID: String) {
        self.account = account
        self.roomID = roomID
    }
    /// A lossless, unambiguous scalar for SwiftData uniqueness; never used as a path.
    public var storageKey: String {
        let components = [account.accountID, account.userID, roomID]
        return (try? JSONEncoder().encode(components).base64EncodedString()) ?? ""
    }
}

public enum MessageRole: String, Codable, Sendable { case user, assistant, system }
public enum DeliveryState: String, Codable, Sendable { case sending, sent, uncertain, failed }
public enum AttachmentKind: String, Codable, Sendable { case image, file, thread, unsupported }

public struct AttachmentReference: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var fileID: String?
    public var name: String
    public var mimeType: String?
    public var byteCount: Int64?
    public var kind: AttachmentKind
    public var destinationURL: URL?
    public init(id: String, fileID: String? = nil, name: String, mimeType: String? = nil,
                byteCount: Int64? = nil, kind: AttachmentKind = .file, destinationURL: URL? = nil) {
        self.id = id; self.fileID = fileID; self.name = name; self.mimeType = mimeType
        self.byteCount = byteCount; self.kind = kind; self.destinationURL = destinationURL
    }
}

public struct UploadedAttachment: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var byteCount: Int64
    public init(id: String, name: String, mimeType: String, byteCount: Int64) {
        self.id = id; self.name = name; self.mimeType = mimeType; self.byteCount = byteCount
    }
    public var reference: AttachmentReference {
        AttachmentReference(id: id, fileID: id, name: name, mimeType: mimeType,
                            byteCount: byteCount, kind: mimeType.hasPrefix("image/") ? .image : .file)
    }
}

public struct Message: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var senderID: String
    public var role: MessageRole
    public var text: String
    public var attachments: [AttachmentReference]
    public var createdAt: Date
    public var updatedAt: Date
    public var requestID: UUID?
    public var delivery: DeliveryState
    public var deliveryError: String?
    public var deletedAt: Date?
    public init(id: String, senderID: String, role: MessageRole, text: String,
                attachments: [AttachmentReference] = [], createdAt: Date = .now,
                updatedAt: Date? = nil, requestID: UUID? = nil, delivery: DeliveryState = .sent,
                deliveryError: String? = nil, deletedAt: Date? = nil) {
        self.id = id; self.senderID = senderID; self.role = role; self.text = text
        self.attachments = attachments; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
        self.requestID = requestID; self.delivery = delivery; self.deliveryError = deliveryError
        self.deletedAt = deletedAt
    }
}

public struct MessagePage: Codable, Sendable {
    public var messages: [Message]
    public var olderCursor: String?
    public init(messages: [Message], olderCursor: String? = nil) {
        self.messages = messages; self.olderCursor = olderCursor
    }
}

public struct PendingAttachment: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var localURL: URL
    public var name: String
    public var uploaded: UploadedAttachment?
    public init(id: UUID = UUID(), localURL: URL, name: String? = nil, uploaded: UploadedAttachment? = nil) {
        self.id = id; self.localURL = localURL; self.name = name ?? localURL.lastPathComponent
        self.uploaded = uploaded
    }
}

public struct PendingSend: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var text: String
    public var attachments: [PendingAttachment]
    public var createdAt: Date
    public var delivery: DeliveryState
    public init(id: UUID = UUID(), text: String, attachments: [PendingAttachment] = [],
                createdAt: Date = .now, delivery: DeliveryState = .sending) {
        self.id = id; self.text = text; self.attachments = attachments
        self.createdAt = createdAt; self.delivery = delivery
    }
    public func message(senderID: String) -> Message {
        Message(id: "pending-\(id.uuidString)", senderID: senderID, role: .user, text: text,
                attachments: attachments.map { $0.uploaded?.reference ?? AttachmentReference(
                    id: $0.id.uuidString, name: $0.name, kind: .file) },
                createdAt: createdAt, requestID: id, delivery: delivery)
    }
}

public struct ConversationSnapshot: Codable, Sendable {
    public var session: DotSession
    public var messages: [Message]
    public var olderCursor: String?
    public var draft: String
    public var draftAttachments: [PendingAttachment]
    public var pendingSends: [PendingSend]
    public init(session: DotSession, messages: [Message] = [], olderCursor: String? = nil,
                draft: String = "", draftAttachments: [PendingAttachment] = [], pendingSends: [PendingSend] = []) {
        self.session = session; self.messages = messages; self.olderCursor = olderCursor
        self.draft = draft; self.draftAttachments = draftAttachments; self.pendingSends = pendingSends
    }
}
