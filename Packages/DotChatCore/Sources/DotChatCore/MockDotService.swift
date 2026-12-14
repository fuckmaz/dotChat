import Foundation

/// Synthetic, network-free data for previews, UI automation, and demos.
public actor MockDotService: DotService {
    public static let session = DotSession(
        account: AccountIdentity(accountID: "demo-workspace", userID: "demo-user"),
        user: UserProfile(id: "demo-user", name: "Alex"),
        dot: DotProfile(id: "demo-dot", displayName: "Orbit", roomID: "demo-room")
    )
    private var connected = false
    private var messages: [Message]
    private var continuations: [UUID: AsyncStream<DotEvent>.Continuation] = [:]
    public init() {
        let date = Date.now.addingTimeInterval(-240)
        messages = [
            Message(id: "demo-1", senderID: "demo-user", role: .user,
                    text: "Help me make space for focused work this week.", createdAt: date),
            Message(id: "demo-2", senderID: "demo-dot", role: .assistant,
                    text: "A little structure can make a big difference.\n\n1. Choose one priority for each morning.\n2. Protect two quiet hours for it.\n3. Keep the afternoon open for smaller tasks.\n\nWhat would you like to move forward first?",
                    createdAt: date.addingTimeInterval(10)),
            Message(id: "demo-3", senderID: "demo-user", role: .user,
                    text: "The new app. Let’s keep it simple and thoughtful.", createdAt: date.addingTimeInterval(90),
                    reactions: [Self.session.dot.id: "❤️"]),
            Message(id: "demo-4", senderID: "demo-dot", role: .assistant,
                    text: "That sounds like a good place to start. I’ll help you turn the next small step into something useful.\n\n**A clear conversation. A little more focus.**",
                    createdAt: date.addingTimeInterval(100))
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
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let count = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard count > 0, count <= 20 * 1024 * 1024 else { throw DotChatError.invalidAttachment("Choose a file up to 20 MiB.") }
        progress(1)
        let mime = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "pdf": "application/pdf"]
        return UploadedAttachment(id: UUID().uuidString, name: file.lastPathComponent,
                                  mimeType: mime[file.pathExtension.lowercased()] ?? "application/octet-stream", byteCount: count)
    }
    public func download(_ attachment: AttachmentReference) async throws -> URL {
        throw DotChatError.transport("Downloads are unavailable in the preview conversation.")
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
