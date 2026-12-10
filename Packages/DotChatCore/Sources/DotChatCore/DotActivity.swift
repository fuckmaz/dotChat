import Foundation

/// Ephemeral server-reported activity. Never stored in conversation history.
public struct DotActivity: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case typing, tools, working }
    public var kind: Kind
    public var text: String?
    public var emoji: String?

    public init(kind: Kind, text: String? = nil, emoji: String? = nil) {
        self.kind = kind; self.text = text; self.emoji = emoji
    }

    public func label(dotName: String) -> String {
        if let text, !text.isEmpty { return text }
        switch kind {
        case .typing: return "\(dotName) is typing…"
        case .tools: return "\(dotName) is using tools…"
        case .working: return "\(dotName) is working…"
        }
    }
}

/// Follows Codex dot/typing.rs: progress revisions, reply boundaries and leases
/// are independent of the room's durable working status.
struct DotActivityTracker {
    struct Lease {
        let activity: DotActivity
        let until: Date
        let afterReply: String?
    }
    private var revision: Int?
    private var request: String?
    private var latestUser: (at: Date, id: String)?
    private var reply: (at: Date, id: String)?
    private var active: Lease?
    private var pending: Lease?

    func activity(now: Date) -> DotActivity? {
        if let request, let latestUser, request != latestUser.id { return nil }
        return active.flatMap { $0.until > now ? $0.activity : nil }
    }
    var nextExpiry: Date? { [active?.until, pending?.until].compactMap { $0 }.min() }

    @discardableResult
    mutating func receive(_ payload: WireJSON, dotMemberID: String, now: Date) -> Bool {
        guard payload["source"]["role"].string == "user",
              payload["source"]["account_user_id"].string == dotMemberID else { return false }
        let progress = payload["progress"]
        let tool = payload["tool_typing"].bool == true
        let inline = progress["inline"]
        let hasInline: Bool
        if case .object = inline { hasInline = true } else { hasInline = false }
        let showing = hasInline || (payload["typing"].bool ?? true)
        var afterReply: String?
        var deferred = false
        if case .object = progress {
            guard let nextRevision = progress["revision"].int, nextRevision >= 0,
                  let id = progress["request_id"].string, !id.isEmpty,
                  revision == nil || nextRevision > revision! else { return false }
            revision = nextRevision
            if let previous = request ?? latestUser?.id, previous != id { reply = nil }
            request = id
            afterReply = progress["after_reply_message_id"].string
            if showing, let reply, afterReply != reply.id {
                guard afterReply != nil else { return false }
                deferred = true
            }
        } else if progress != .null {
            return false
        } else if tool {
            request = nil
        } else if request != nil {
            // Legacy mirrors cannot overwrite revisioned progress or its stop.
            return false
        }
        let seconds: TimeInterval = hasInline ? 6 : tool ? 30 : 8
        let text = [inline["text"].string, inline["short_text"].string]
            .compactMap { $0 }.map(Self.clean).first { !$0.isEmpty }
        let rawEmoji = inline["image"]["type"].string == "emoji"
            ? inline["image"]["emoji"].string : inline["emoji"].string
        let emoji = rawEmoji.map(Self.clean).flatMap { $0.count <= 8 && !$0.isEmpty ? $0 : nil }
        let lease = showing ? Lease(activity: DotActivity(kind: tool ? .tools : hasInline ? .working : .typing,
            text: text, emoji: emoji), until: now.addingTimeInterval(seconds), afterReply: afterReply) : nil
        if deferred { pending = lease }
        else { active = lease; pending = nil }
        return true
    }

    mutating func observe(_ message: Message, hideIndicator: Bool = false) {
        if message.role == .user {
            if let latestUser, (message.createdAt, message.id) <= (latestUser.at, latestUser.id) { return }
            if let request, request != message.id, latestUser?.id == request {
                active = nil; pending = nil; self.request = nil
            }
            latestUser = (message.createdAt, message.id)
            if let reply, message.createdAt > reply.at { self.reply = nil }
        } else if message.role == .assistant, hideIndicator {
            if let latestUser, message.createdAt < latestUser.at { return }
            if let reply, (message.createdAt, message.id) <= (reply.at, reply.id) { return }
            if pending?.afterReply == message.id { active = pending; pending = nil }
            else if active?.afterReply != message.id { active = nil }
            reply = (message.createdAt, message.id)
        }
    }

    mutating func recoverUser(_ message: Message) {
        // Old history on first open must not suppress proactive activity.
        if latestUser != nil, message.role == .user { observe(message) }
    }

    mutating func expire(now: Date) {
        if let active, active.until <= now { self.active = nil }
        if let pending, pending.until <= now { self.pending = nil }
    }
    private static func clean(_ text: String) -> String {
        let normalized = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(String(normalized.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(240))
    }
}
