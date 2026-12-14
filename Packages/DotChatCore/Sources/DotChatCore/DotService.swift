import Foundation

public enum ConnectionStatus: String, Codable, Sendable {
    case disconnected, connecting, connected, reconnecting, authenticationRequired, unavailable
}

public enum DotEvent: Sendable {
    case message(Message)
    case messageChanged(String)
    case connection(ConnectionStatus)
    case working(Bool)
    case activity(DotActivity?)
    case profile(DotSession)
    case historyInvalidated
    case notice(String)
}

public enum DotChatError: Error, LocalizedError, Sendable, Equatable {
    case missingCodex
    case incompatibleCodex(String)
    case authenticationRequired
    case accountChanged
    case dotUnavailable
    case notConnected
    case invalidAttachment(String)
    case transport(String)
    case unexpectedResponse
    case rateLimited(retryAfter: TimeInterval?)
    case deliveryUncertain
    public var errorDescription: String? {
        switch self {
        case .missingCodex: "Install Codex to connect your ChatGPT account."
        case .incompatibleCodex(let detail): "This Codex version is incompatible. \(detail)"
        case .authenticationRequired: "Sign in to ChatGPT through Codex to continue."
        case .accountChanged: "Your ChatGPT account changed. Reconnect to load the correct conversation."
        case .dotUnavailable: "Your Dot is unavailable in this account or workspace."
        case .notConnected: "Connect to your Dot first."
        case .invalidAttachment(let detail): detail
        case .transport(let detail): detail
        case .unexpectedResponse: "The Dot service returned an unexpected response."
        case .rateLimited: "The Dot service is busy. Please try again shortly."
        case .deliveryUncertain: "Delivery could not be confirmed. Refresh before retrying."
        }
    }
}

public protocol DotService: Sendable {
    func currentAccountIdentity() async throws -> AccountIdentity?
    func connect() async throws -> DotSession
    func refreshProfile() async throws -> DotSession
    func history(before: String?) async throws -> MessagePage
    func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message
    func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment
    func download(_ attachment: AttachmentReference) async throws -> URL
    func events() async -> AsyncStream<DotEvent>
    func disconnect() async
}

public extension DotService {
    /// A service without a local authentication broker cannot safely restore an
    /// account cache before connecting, so the default withholds its identity.
    func currentAccountIdentity() async throws -> AccountIdentity? { nil }
}
