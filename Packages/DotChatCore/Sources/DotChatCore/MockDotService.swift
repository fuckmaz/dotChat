import Foundation

/// Synthetic, network-free data for previews, UI automation, and demos.
public actor MockDotService: DotService {
    public static let session = DotSession(
        account: AccountIdentity(accountID: "demo-workspace", userID: "demo-user"),
        user: UserProfile(id: "demo-user", name: "Alex"),
        dot: DotProfile(id: "demo-dot", displayName: "Merlin", roomID: "demo-room")
    )
    private let uploads = NSCache<NSString, NSData>()
    private var connected = false
    private var messages: [Message]
    private var continuations: [UUID: AsyncStream<DotEvent>.Continuation] = [:]
    public init() {
        uploads.totalCostLimit = 64 * 1024 * 1024
        let date = Date.now.addingTimeInterval(-240)
        messages = [
            Message(id: "demo-1", senderID: "demo-user", role: .user,
                    text: "Tell me the easiest joke you know.", createdAt: date),
            Message(id: "demo-2", senderID: "demo-dot", role: .assistant,
                    text: "Why did the scarecrow win an award?\n\nBecause he was **outstanding in his field.**",
                    createdAt: date.addingTimeInterval(6)),
            Message(id: "demo-3", senderID: "demo-user", role: .user,
                    text: "I don’t get it. What did he do?", createdAt: date.addingTimeInterval(40)),
            Message(id: "demo-4", senderID: "demo-dot", role: .assistant,
                    text: "“Outstanding” means he was really good at his job.\n\nBut he was also literally *out standing in his field.*",
                    createdAt: date.addingTimeInterval(51)),
            Message(id: "demo-5", senderID: "demo-user", role: .user,
                    text: "Isn’t that what all scarecrows do?", createdAt: date.addingTimeInterval(105),
                    reactions: [Self.session.dot.id: "❤️"]),
            Message(id: "demo-6", senderID: "demo-dot", role: .assistant,
                    text: "Alex, please just let him have this.", createdAt: date.addingTimeInterval(111))
        ]
    }
    public func currentAccountIdentity() async throws -> AccountIdentity? { Self.session.account }
    public func connect() async throws -> DotSession {
        connected = true; emit(.connection(.connected)); return Self.session
    }
    public func refreshProfile() async throws -> DotSession {
        guard connected else { throw DotChatError.notConnected }; return Self.session
    }
    public func history(before: String?) async throws -> MessagePage {
        guard connected else { throw DotChatError.notConnected }
        return MessagePage(messages: before == nil ? messages : [])
    }
    public func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message {
        guard connected else { throw DotChatError.notConnected }
        guard attachments.count <= AttachmentPolicy.maxCount else {
            throw DotChatError.invalidAttachment("Attach up to ten files to a message.")
        }
        if let existing = messages.first(where: { $0.requestID == requestID }) { return existing }
        let sent = Message(id: UUID().uuidString, senderID: Self.session.user.id, role: .user,
                           text: text, attachments: attachments.map(\.reference), requestID: requestID)
        messages.append(sent); emit(.message(sent)); emit(.working(true))
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            await self?.reply()
        }
        return sent
    }
    private func reply() {
        guard connected else { return }
        let message = Message(id: UUID().uuidString, senderID: Self.session.dot.id, role: .assistant,
                              text: "I’ve got it. Let’s work through this together.")
        messages.append(message); emit(.message(message)); emit(.working(false))
    }
    public func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment {
        guard connected else { throw DotChatError.notConnected }
        let (data, name, mime) = try AttachmentPolicy.read(file)
        let id = UUID().uuidString
        uploads.setObject(data as NSData, forKey: id as NSString, cost: data.count)
        progress(1)
        return UploadedAttachment(id: id, name: name, mimeType: mime, byteCount: Int64(data.count))
    }
    public func download(_ attachment: AttachmentReference) async throws -> URL {
        guard connected else { throw DotChatError.notConnected }
        guard let id = attachment.fileID, let data = uploads.object(forKey: id as NSString) else {
            throw DotChatError.transport("This file is no longer available in the preview conversation.")
        }
        let name = (attachment.name as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { throw DotChatError.unexpectedResponse }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dotChat-downloads/\(UUID())")
        let destination = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            try data.write(to: destination, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
    public func events() async -> AsyncStream<DotEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in Task { await self?.removeContinuation(id) } }
        }
    }
    public func disconnect() async {
        connected = false; emit(.connection(.disconnected))
        continuations.values.forEach { $0.finish() }; continuations.removeAll()
    }
    private func emit(_ event: DotEvent) { continuations.values.forEach { $0.yield(event) } }
    private func removeContinuation(_ id: UUID) { continuations.removeValue(forKey: id) }
}
