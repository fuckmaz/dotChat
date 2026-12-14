import Foundation

// Internal ChatGPT wire shapes verified against OpenAI Codex revision
// a54d700dd8b59490c037d65884ffe90d2d7b7574, tui/src/dot/{transport,live,upload}.rs.
// This backend is not a public API; keep its schema confined to this adapter.
enum WireJSON: Codable, Sendable, Equatable {
    case object([String: WireJSON]), array([WireJSON]), string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let x = try? c.decode(Bool.self) { self = .bool(x) }
        else if let x = try? c.decode(String.self) { self = .string(x) }
        else if let x = try? c.decode(Double.self) { self = .number(x) }
        else if let x = try? c.decode([String: WireJSON].self) { self = .object(x) }
        else { self = .array(try c.decode([WireJSON].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let x): try c.encode(x)
        case .array(let x): try c.encode(x)
        case .string(let x): try c.encode(x)
        case .number(let x): try c.encode(x)
        case .bool(let x): try c.encode(x)
        case .null: try c.encodeNil()
        }
    }
    subscript(_ key: String) -> WireJSON { if case .object(let x) = self { return x[key] ?? .null }; return .null }
    var string: String? { if case .string(let x) = self { return x }; return nil }
    var array: [WireJSON] { if case .array(let x) = self { return x }; return [] }
    var bool: Bool? { if case .bool(let x) = self { return x }; return nil }
    var int: Int? { if case .number(let x) = self, x.isFinite, x >= Double(Int.min), x < Double(Int.max) { return Int(x) }; return nil }
}

struct WireProfile: Decodable, Sendable {
    let id: String
    let displayName: String
    let avatarURL: URL?
    let messagingRoomID: String?
    let scope: String?
    enum CodingKeys: String, CodingKey {
        case id, scope
        case displayName = "display_name", avatarURL = "avatar_url", messagingRoomID = "messaging_room_id"
    }
}
struct WirePrimary: Decodable, Sendable { let profile: WireProfile? }
struct WireMember: Decodable, Sendable {
    let accountUserID: String
    let aeonID: String?
    let name: String?
    let avatarURL: URL?
    enum CodingKeys: String, CodingKey {
        case name
        case accountUserID = "account_user_id", aeonID = "aeon_id", avatarURL = "avatar_url"
    }
}
struct WireRoom: Decodable, Sendable {
    let id: String
    let aeonID: String
    let members: [WireMember]
    enum CodingKeys: String, CodingKey { case id, members; case aeonID = "aeon_id" }
    func participantIDs(dotID: String, expectedViewerID: String) throws -> (viewer: WireMember, dot: WireMember) {
        guard aeonID == dotID,
              let viewer = members.first(where: { $0.aeonID == nil }),
              let dot = members.first(where: { $0.aeonID == dotID }),
              viewer.accountUserID == expectedViewerID else { throw DotChatError.accountChanged }
        return (viewer, dot)
    }
}
struct WirePage: Decodable, Sendable {
    let items: [WireMessage]
    let prevCursor: String?
    enum CodingKeys: String, CodingKey { case items; case prevCursor = "prev_cursor" }
}
struct WireMessage: Decodable, Sendable {
    let id: String
    let createdAt: String
    let updatedAt: String?
    let role: String
    let accountUserID: String?
    let content: WireContent
    let requestID: String?
    let deletedAt: String?
    let reactions: [String: String]
    enum CodingKeys: String, CodingKey {
        case id, role, content, reactions
        case createdAt = "created_at", updatedAt = "updated_at", accountUserID = "account_user_id"
        case requestID = "request_id", deletedAt = "deleted_at"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        updatedAt = try? c.decode(String.self, forKey: .updatedAt)
        role = (try? c.decode(String.self, forKey: .role)) ?? "system"
        accountUserID = try? c.decode(String.self, forKey: .accountUserID)
        content = (try? c.decode(WireContent.self, forKey: .content)) ?? WireContent()
        requestID = try? c.decode(String.self, forKey: .requestID)
        deletedAt = try? c.decode(String.self, forKey: .deletedAt)
        let rawReactions = (try? c.decode([String: WireJSON].self, forKey: .reactions)) ?? [:]
        reactions = rawReactions.reduce(into: [:]) { result, entry in
            guard !entry.key.isEmpty, entry.key.count <= 256,
                  let emoji = entry.value.string, !emoji.isEmpty, emoji.count <= 8, emoji.utf8.count <= 128,
                  !emoji.unicodeScalars.contains(where: { $0.properties.generalCategory == .control
                      || $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator }) else { return }
            result[entry.key] = emoji
        }
    }
    func domain(viewerID: String, dotMemberID: String) throws -> Message {
        guard let date = WireDates.parse(createdAt) else { throw DotChatError.unexpectedResponse }
        let author = accountUserID ?? "system"
        let mappedRole: MessageRole = author == dotMemberID ? .assistant : (author == viewerID ? .user : .system)
        return Message(id: id, senderID: author, role: mappedRole, text: content.text ?? "",
                       attachments: content.attachments.enumerated().map { $0.element.domain(messageID: id, index: $0.offset) },
                       createdAt: date, updatedAt: updatedAt.flatMap(WireDates.parse),
                       requestID: requestID.flatMap(UUID.init(uuidString:)), deletedAt: deletedAt.flatMap(WireDates.parse),
                       reactions: reactions.filter { $0.key == viewerID || $0.key == dotMemberID })
    }
}
struct WireContent: Decodable, Sendable {
    let text: String?
    let attachments: [WireAttachment]
    enum CodingKeys: String, CodingKey { case text, attachments }
    init() { text = nil; attachments = [] }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try? c.decode(String.self, forKey: .text)
        let raw = (try? c.decode([WireJSON].self, forKey: .attachments)) ?? []
        attachments = raw.map(WireAttachment.init)
    }
}
struct WireAttachment: Sendable {
    let type: String
    let fileID: String?
    let threadID: String?
    let name: String?
    let mime: String?
    let byteCount: Int64?
    init(_ raw: WireJSON) {
        type = raw["type"].string ?? "unknown"
        fileID = raw["file_id"].string
        threadID = raw["thread_id"].string
        name = raw["file"]["name"].string ?? raw["name"].string
        mime = raw["file"]["mime_type"].string ?? raw["mime_type"].string
        let size = raw["file"]["size_bytes"].int ?? raw["size_bytes"].int
            ?? raw["file"]["size"].int ?? raw["size"].int
        byteCount = size.flatMap { $0 >= 0 ? Int64($0) : nil }
    }
    func domain(messageID: String, index: Int) -> AttachmentReference {
        if type == "file", let fileID {
            return AttachmentReference(id: "\(messageID)-\(index)", fileID: fileID,
                                       name: name ?? "Attachment", mimeType: mime, byteCount: byteCount,
                                       kind: mime?.hasPrefix("image/") == true ? .image : .file)
        }
        if type == "thread", let threadID,
           let destination = URL(string: "https://chatgpt.com/c/\(threadID)") {
            return AttachmentReference(id: "\(messageID)-\(index)", name: "View work in ChatGPT", kind: .thread, destinationURL: destination)
        }
        return AttachmentReference(id: "\(messageID)-\(index)", name: "View content in ChatGPT", kind: .unsupported,
                                   destinationURL: URL(string: "https://chatgpt.com/dots"))
    }
}
enum WireDates {
    static func parse(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        return ISO8601DateFormatter().date(from: value)
    }
}
struct WireSend: Encodable, Sendable {
    struct Content: Encodable, Sendable {
        struct File: Encodable, Sendable {
            let type = "file"
            let fileID: String
            enum CodingKeys: String, CodingKey { case type; case fileID = "file_id" }
        }
        let text: String
        let attachments: [File]
    }
    let content: Content
    let requestID: String
    let idempotencyToken: String
    enum CodingKeys: String, CodingKey { case content; case requestID = "request_id", idempotencyToken = "idempotency_token" }
    init(text: String, files: [UploadedAttachment], requestID: UUID) {
        content = Content(text: text, attachments: files.map { Content.File(fileID: $0.id) })
        self.requestID = requestID.uuidString.lowercased()
        idempotencyToken = self.requestID
    }
}
struct WireFileMetadata: Decodable, Sendable {
    let id: String
    let mimeType: String
    let name: String?
    let downloadURL: String
    enum CodingKeys: String, CodingKey { case id, name; case mimeType = "mime_type", downloadURL = "download_url" }
}

enum DotURLPolicy {
    static let backend = URL(string: "https://chatgpt.com/backend-api/")!
    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 256 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
    static func downloadURL(_ value: String, base: URL = backend) throws -> (url: URL, authorized: Bool) {
        guard !value.hasPrefix("//"), !value.contains("\\"),
              let url = URL(string: value, relativeTo: base)?.absoluteURL,
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { throw DotChatError.unexpectedResponse }
        if host == "chatgpt.com" {
            let paths = ["/backend-api/estuary/content", "/backend-api/estuary/content/", "/backend-api/estuary/decryption_proxy"]
            guard paths.contains(url.path) || url.path.hasPrefix("/backend-api/estuary/public_content/enc/") else {
                throw DotChatError.unexpectedResponse
            }
            return (url, true)
        }
        guard host.hasSuffix(".oaiusercontent.com") || host.hasSuffix(".blob.core.windows.net") else {
            throw DotChatError.unexpectedResponse
        }
        return (url, false)
    }
}
