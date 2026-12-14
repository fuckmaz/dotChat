import Foundation
import Synchronization
import UniformTypeIdentifiers

protocol DotHTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    func downloadFile(for request: URLRequest) async throws -> (URL, HTTPURLResponse)
    func upload(for request: URLRequest, body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse)
}

extension DotHTTPClient {
    // In-memory transports used by synthetic tests.
    func downloadFile(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .atomic)
        return (file, response)
    }

    func upload(for request: URLRequest, body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.httpBody = body
        return try await data(for: request)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
final class DotNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
/// One file per session. The serial URLSession delegate queue owns all
/// mutable state after resume. Cancellation only touches the session.
private final class FileTransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let maxBytes = 100 * 1024 * 1024
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var handle: FileHandle?
    private var count = 0
    private var failure: Error?
    private var result: CheckedContinuation<(URL, HTTPURLResponse), Error>?
    private let tooLarge = DotChatError.invalidAttachment("This attachment is too large to preview.")

    func run(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> (URL, HTTPURLResponse) {
        try Task.checkCancellation()
        try Data().write(to: file, options: .withoutOverwriting)
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            handle = try FileHandle(forWritingTo: file)
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let task = session.dataTask(with: request)
            let armed = Mutex(false)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    result = continuation
                    // A suspended task can complete on cancellation. Install
                    // its continuation before allowing cancel to reach it.
                    armed.withLock { $0 = true }
                    if Task.isCancelled { task.cancel() } else { task.resume() }
                }
            } onCancel: {
                if armed.withLock({ $0 }) { task.cancel() }
            }
        } catch {
            try? handle?.close()
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        if response.expectedContentLength > Self.maxBytes { failure = tooLarge }
        completionHandler(failure == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            guard data.count <= Self.maxBytes - count else { throw tooLarge }
            try handle?.write(contentsOf: data)
            count += data.count
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let continuation = result else { return }
        result = nil
        do {
            try handle?.close()
            handle = nil
            if let error = failure ?? error { throw error }
            guard let http = task.response as? HTTPURLResponse else { throw DotChatError.unexpectedResponse }
            continuation.resume(returning: (file, http))
        } catch { continuation.resume(throwing: error) }
    }
}

final class DotURLSessionClient: DotHTTPClient, @unchecked Sendable {
    let session: URLSession
    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        session = URLSession(configuration: configuration, delegate: DotNoRedirectDelegate(), delegateQueue: nil)
    }
    func downloadFile(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try await FileTransferDelegate().run(request, configuration: session.configuration)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw DotChatError.unexpectedResponse }
        return (data, http)
    }
    func upload(for request: URLRequest, body: Data, progress: @escaping @Sendable (Double) -> Void) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.httpBody = nil
        let (data, response) = try await session.upload(for: request, from: body, delegate: UploadProgressDelegate(progress))
        guard let http = response as? HTTPURLResponse else { throw DotChatError.unexpectedResponse }
        return (data, http)
    }
}

/// The user's actual ChatGPT Dot room. Authentication comes from Codex; this
/// adapter does not create Responses API conversations or execute Codex turns.
public actor LiveDotService: DotService {
    struct Context: Sendable {
        let session: DotSession
        let dotMemberID: String
    }
    private let auth: any CodexCredentialProviding
    private let http: any DotHTTPClient
    private let network: DotURLSessionClient
    private let liveUpdates: Bool
    private var context: Context?
    private var generation = 0
    private var listeners: [UUID: AsyncStream<DotEvent>.Continuation] = [:]
    private var liveTask: Task<Void, Never>?
    private var presenceTask: Task<Void, Never>?
    private var heartbeatExpiry: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var messagingOffset: String?
    private var presenceID: String?
    private var presenceRevision: Int?
    private var earlyActivity: [String: WireJSON] = [:]
    private var isWorking = false
    private var activityTracker = DotActivityTracker()
    private var inlineActivity: DotActivity?
    private var backendNotBefore: Date?

    public init(codexPath: String? = nil) {
        auth = CodexAuthBroker(executablePath: codexPath)
        let client = DotURLSessionClient()
        http = client; network = client; liveUpdates = true
    }
    init(auth: any CodexCredentialProviding, http: any DotHTTPClient, liveUpdates: Bool = false) {
        self.auth = auth; self.http = http; network = DotURLSessionClient(); self.liveUpdates = liveUpdates
    }
    public func signInURL() async throws -> URL { try await auth.beginLogin() }
    public func currentAccountIdentity() async throws -> AccountIdentity? {
        let identity = try await auth.credential(refresh: false).identity
        if let context, context.session.account != identity { invalidateAccount() }
        return identity
    }

    public func connect() async throws -> DotSession {
        stopNetwork()
        context = nil
        let currentGeneration = generation
        emit(.connection(.connecting))
        do {
            let credential = try await auth.credential(refresh: false)
            let sessionContext = try await discover(expected: credential.identity)
            guard generation == currentGeneration else { throw CancellationError() }
            context = sessionContext
            emit(.profile(sessionContext.session)); emit(.connection(.connected))
            if liveUpdates { liveTask = Task { [weak self] in await self?.listen(generation: currentGeneration) } }
            return sessionContext.session
        } catch {
            if generation == currentGeneration { emit(.connection(connectionStatus(for: error))) }
            throw error
        }
    }
    public func refreshProfile() async throws -> DotSession {
        guard let previous = context else { throw DotChatError.notConnected }
        let currentGeneration = generation
        let updated = try await discover(expected: previous.session.account)
        guard generation == currentGeneration else { throw CancellationError() }
        guard updated.session.dot.id == previous.session.dot.id,
              updated.session.dot.roomID == previous.session.dot.roomID else {
            invalidateAccount(); throw DotChatError.accountChanged
        }
        context = updated; emit(.profile(updated.session))
        return updated.session
    }
    private func discover(expected: AccountIdentity) async throws -> Context {
        let primary: WirePrimary = try await json(path: "tbo/primary", expected: expected)
        guard let profile = primary.profile, profile.scope != "shared",
              let roomID = profile.messagingRoomID, !profile.id.isEmpty, DotURLPolicy.validID(roomID) else {
            throw DotChatError.dotUnavailable
        }
        let room: WireRoom = try await json(path: "messaging/rooms/\(roomID)", expected: expected)
        guard room.id == roomID else { throw DotChatError.unexpectedResponse }
        let members = try room.participantIDs(dotID: profile.id, expectedViewerID: expected.userID)
        let dot = DotProfile(id: profile.id, displayName: profile.displayName,
                             avatarURL: profile.avatarURL ?? members.dot.avatarURL, roomID: roomID)
        let user = UserProfile(id: members.viewer.accountUserID, name: members.viewer.name ?? "You", avatarURL: members.viewer.avatarURL)
        return Context(session: DotSession(account: expected, user: user, dot: dot), dotMemberID: members.dot.accountUserID)
    }
    public func history(before: String? = nil) async throws -> MessagePage {
        guard let context else { throw DotChatError.notConnected }
        return try await history(before: before, context: context)
    }
    private func history(before: String?, context: Context) async throws -> MessagePage {
        var query = [URLQueryItem(name: "limit", value: "20")]
        if let before { query.append(URLQueryItem(name: "before", value: before)) }
        let page: WirePage = try await json(path: "messaging/rooms/\(context.session.dot.roomID)/messages",
                                            query: query, expected: context.session.account)
        let messages = try page.items.map { try $0.domain(viewerID: context.session.user.id, dotMemberID: context.dotMemberID) }
        for message in messages { activityTracker.recoverUser(message) }
        publishActivity()
        return MessagePage(messages: messages,
                           olderCursor: page.prevCursor ?? (page.items.count == 20 ? page.items.first?.id : nil))
    }
    public func send(text: String, attachments: [UploadedAttachment], requestID: UUID) async throws -> Message {
        guard let context else { throw DotChatError.notConnected }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else {
            throw DotChatError.invalidAttachment("Write a message or attach a file first.")
        }
        guard attachments.count <= 10, attachments.allSatisfy({ DotURLPolicy.validID($0.id) }) else {
            throw DotChatError.invalidAttachment("Attach up to ten files to a message.")
        }
        let body = try JSONEncoder().encode(WireSend(text: text, files: attachments, requestID: requestID))
        do {
            let response: WireMessage = try await json(path: "messaging/rooms/\(context.session.dot.roomID)/messages",
                                                       method: "POST", body: body, expected: context.session.account)
            guard response.requestID.flatMap(UUID.init(uuidString:)) == requestID else { throw DotChatError.deliveryUncertain }
            let message = try response.domain(viewerID: context.session.user.id, dotMemberID: context.dotMemberID)
            activityTracker.observe(message)
            publishActivity()
            return message
        } catch {
            if error is CancellationError { throw error }
            if let error = error as? DotChatError {
                switch error {
                case .accountChanged, .authenticationRequired, .dotUnavailable, .rateLimited, .invalidAttachment, .missingCodex, .incompatibleCodex: throw error
                default: break
                }
            }
            // A POST timeout is ambiguous. Read back the immutable UUID before
            // returning uncertainty; never publish a second UUID automatically.
            if let page = try? await history(before: nil, context: context),
               let confirmed = page.messages.first(where: { $0.requestID == requestID }) {
                activityTracker.observe(confirmed); publishActivity()
                return confirmed
            }
            throw DotChatError.deliveryUncertain
        }
    }
    public func upload(file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadedAttachment {
        guard let context else { throw DotChatError.notConnected }
        let active = generation
        let (bytes, name, mime) = try await Task.detached(priority: .userInitiated) {
            try Self.attachmentBytes(file)
        }.value
        guard generation == active else { throw CancellationError() }
        progress(0)
        let boundary = UUID().uuidString
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(escaped)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8)
        body.append(bytes); body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let response = try await request(path: "messaging/rooms/\(context.session.dot.roomID)/files", method: "POST", body: body,
                                         contentType: "multipart/form-data; boundary=\(boundary)", expected: context.session.account, timeout: 180, uploadProgress: progress)
        let value = try JSONDecoder().decode(WireJSON.self, from: response)
        guard let id = value["id"].string, DotURLPolicy.validID(id) else { throw DotChatError.unexpectedResponse }
        progress(1)
        return UploadedAttachment(id: id, name: name, mimeType: mime, byteCount: Int64(bytes.count))
    }
    static func attachmentBytes(_ file: URL) throws -> (Data, String, String) {
        guard file.isFileURL else { throw DotChatError.invalidAttachment("Choose a local file.") }
        let attributes = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true else { throw DotChatError.invalidAttachment("Choose a regular file.") }
        guard let size = attributes.fileSize, size > 0, size <= 20 * 1024 * 1024 else {
            throw DotChatError.invalidAttachment("Files must be nonempty and no larger than 20 MiB.")
        }
        let name = file.lastPathComponent
        guard name.count <= 128, !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw DotChatError.invalidAttachment("Choose a file with a shorter, valid filename.")
        }
        let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif",
                     "heic": "image/heic", "heif": "image/heif", "pdf": "application/pdf", "txt": "text/plain",
                     "md": "text/markdown", "csv": "text/csv"]
        guard let mime = types[file.pathExtension.lowercased()] else {
            throw DotChatError.invalidAttachment("Choose an image, PDF, text, Markdown, or CSV file.")
        }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !bytes.isEmpty, bytes.count <= 20 * 1024 * 1024 else { throw DotChatError.invalidAttachment("The file changed or exceeds 20 MiB.") }
        return (bytes, name, mime)
    }
    public func download(_ attachment: AttachmentReference) async throws -> URL {
        guard let context else { throw DotChatError.notConnected }
        guard let id = attachment.fileID, DotURLPolicy.validID(id) else { throw DotChatError.invalidAttachment("This attachment cannot be downloaded.") }
        let active = generation
        if let size = attachment.byteCount, size > FileTransferDelegate.maxBytes {
            throw DotChatError.invalidAttachment("This attachment is too large to preview.")
        }
        let metadata: WireFileMetadata = try await json(path: "messaging/rooms/\(context.session.dot.roomID)/files/\(id)", expected: context.session.account)
        guard metadata.id == id else { throw DotChatError.unexpectedResponse }
        let location = try DotURLPolicy.downloadURL(metadata.downloadURL)
        var request = URLRequest(url: location.url, timeoutInterval: 60)
        request.setValue("dotChat/0.1.0", forHTTPHeaderField: "User-Agent")
        if location.authorized {
            let credential = try await admittedCredential(matching: context.session.account)
            authorize(&request, credential: credential)
        }
        let (temporary, response) = try await http.downloadFile(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        try await checkIdentity(context.session.account)
        guard generation == active else { throw CancellationError() }
        if location.authorized { recordThrottle(response) }
        try Self.validate(response)
        guard let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= FileTransferDelegate.maxBytes else { throw DotChatError.invalidAttachment("This attachment is too large to preview.") }
        let result = try await Task.detached(priority: .userInitiated) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dotChat-downloads", isDirectory: true).appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let proposed = URL(fileURLWithPath: metadata.name ?? attachment.name).lastPathComponent
            let clean = String(proposed.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(128)
            let name = clean.isEmpty || clean == "." || clean == ".." ? "Attachment" : String(clean)
            let destination = folder.appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: temporary, to: destination)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
                return destination
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }.value
        do {
            try await checkIdentity(context.session.account)
            try Task.checkCancellation()
            guard generation == active else { throw CancellationError() }
            return result
        } catch {
            try? FileManager.default.removeItem(at: result.deletingLastPathComponent())
            throw error
        }
    }
    public func events() async -> AsyncStream<DotEvent> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(256)) { continuation in
            listeners[id] = continuation
            continuation.onTermination = { [weak self] _ in Task { await self?.removeListener(id) } }
        }
    }
    private func removeListener(_ id: UUID) { listeners.removeValue(forKey: id) }
    private func emit(_ event: DotEvent) { for continuation in listeners.values { continuation.yield(event) } }
    public func disconnect() async {
        stopNetwork(); context = nil
        await auth.close()
        emit(.connection(.disconnected))
    }
    private func stopNetwork() {
        generation += 1
        liveTask?.cancel(); liveTask = nil
        presenceTask?.cancel(); presenceTask = nil
        heartbeatExpiry?.cancel(); heartbeatExpiry = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        presenceID = nil; presenceRevision = nil; earlyActivity.removeAll(); messagingOffset = nil
        setWorking(false)
        activityTracker = DotActivityTracker()
        publishActivity()
    }
    private func invalidateAccount() {
        stopNetwork(); context = nil
        emit(.connection(.authenticationRequired)); emit(.notice(DotChatError.accountChanged.localizedDescription))
    }
    private func setWorking(_ value: Bool) { if isWorking != value { isWorking = value; emit(.working(value)) } }
    private func publishActivity() {
        let value = activityTracker.activity(now: .now)
        if inlineActivity != value { inlineActivity = value; emit(.activity(value)) }
        heartbeatExpiry?.cancel(); heartbeatExpiry = nil
        guard let expiry = activityTracker.nextExpiry else { return }
        let active = generation
        heartbeatExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) } catch { return }
            await self?.expireActivity(generation: active, expiry: expiry)
        }
    }
    private func expireActivity(generation active: Int, expiry: Date) {
        guard generation == active, activityTracker.nextExpiry == expiry else { return }
        activityTracker.expire(now: .now)
        publishActivity()
    }
    private func connectionStatus(for error: any Error) -> ConnectionStatus {
        if let error = error as? DotChatError {
            switch error { case .authenticationRequired, .accountChanged: return .authenticationRequired
            case .dotUnavailable: return .unavailable
            default: break }
        }
        return .disconnected
    }
    private func credential(matching expected: AccountIdentity, refresh: Bool = false) async throws -> CodexCredential {
        let active = generation
        let value = try await auth.credential(refresh: refresh)
        guard generation == active else { throw CancellationError() }
        guard value.identity == expected else { invalidateAccount(); throw DotChatError.accountChanged }
        return value
    }
    private func checkIdentity(_ expected: AccountIdentity) async throws { _ = try await credential(matching: expected) }
    private func recordThrottle(_ response: HTTPURLResponse) {
        guard response.statusCode == 429,
              let delay = RetryAfterPolicy.delay(response.value(forHTTPHeaderField: "Retry-After")) else { return }
        let deadline = Date.now.addingTimeInterval(delay)
        if backendNotBefore == nil || deadline > backendNotBefore! { backendNotBefore = deadline }
    }
    private func wait(until deadline: Date, generation active: Int) async throws {
        while true {
            try Task.checkCancellation()
            guard generation == active else { throw CancellationError() }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return }
            // Large but finite server delays cannot overflow Duration; cancellation
            // remains responsive and the deadline is checked after every chunk.
            try await Task.sleep(for: .seconds(min(remaining, 30)))
        }
    }
    private func admittedCredential(matching expected: AccountIdentity, refresh: Bool = false) async throws -> CodexCredential {
        let active = generation
        while true {
            if let deadline = backendNotBefore { try await wait(until: deadline, generation: active) }
            let value = try await credential(matching: expected, refresh: refresh)
            guard generation == active else { throw CancellationError() }
            // Another in-flight request may have extended the window while the
            // authentication broker was awaited. Recheck before network admission.
            if let deadline = backendNotBefore, deadline > .now { continue }
            return value
        }
    }
    private func authorize(_ request: inout URLRequest, credential: CodexCredential) {
        request.setValue("Bearer \(credential.token)", forHTTPHeaderField: "Authorization")
        request.setValue(credential.identity.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
    }
    private func request(path: String, query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil,
                         contentType: String = "application/json", expected: AccountIdentity, timeout: TimeInterval = 30,
                         uploadProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        let active = generation
        guard let url = URL(string: path, relativeTo: DotURLPolicy.backend)?.absoluteURL,
              url.host == "chatgpt.com", url.path.hasPrefix("/backend-api/") else { throw DotChatError.unexpectedResponse }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, timeoutInterval: timeout)
        request.httpMethod = method; request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("dotChat/0.1.0", forHTTPHeaderField: "User-Agent")
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        for attempt in 0...1 {
            let credential = try await admittedCredential(matching: expected, refresh: attempt == 1)
            guard generation == active else { throw CancellationError() }
            authorize(&request, credential: credential)
            let (data, response) = if let body, let uploadProgress {
                try await http.upload(for: request, body: body, progress: uploadProgress)
            } else {
                try await http.data(for: request)
            }
            try Task.checkCancellation()
            guard generation == active else { throw CancellationError() }
            try await checkIdentity(expected)
            if response.statusCode == 401, attempt == 0 { continue }
            recordThrottle(response)
            try Self.validate(response)
            return data
        }
        throw DotChatError.authenticationRequired
    }
    private func json<T: Decodable & Sendable>(path: String, query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil,
                                               expected: AccountIdentity) async throws -> T {
        let data = try await request(path: path, query: query, method: method, body: body, expected: expected)
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw DotChatError.unexpectedResponse }
    }
    private static func validate(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200...299: return
        case 401: throw DotChatError.authenticationRequired
        case 403, 404, 410: throw DotChatError.dotUnavailable
        case 429:
            throw DotChatError.rateLimited(retryAfter: RetryAfterPolicy.delay(response.value(forHTTPHeaderField: "Retry-After")))
        case 400, 413, 415: throw DotChatError.invalidAttachment("The service could not accept this message or attachment.")
        default: throw DotChatError.transport("Could not reach Dot messaging. Please try again.")
        }
    }

    // Real-time room protocol from Codex tui/src/dot/live.rs. Message updates
    // invalidate paged history; complete add payloads can be displayed immediately.
    private func listen(generation active: Int) async {
        var failures = 0
        while !Task.isCancelled, generation == active, let context {
            do {
                let result: WireJSON = try await json(path: "celsius/ws/user", expected: context.session.account)
                guard let value = result["websocket_url"].string, let url = URL(string: value), url.scheme == "wss" else {
                    throw DotChatError.unexpectedResponse
                }
                let task = network.session.webSocketTask(with: url)
                socket = task; task.resume()
                var subscription: [String: WireJSON] = ["type": .string("subscribe"), "topic_id": .string("calpico-chatgpt-messaging")]
                if let messagingOffset { subscription["offset"] = .string(messagingOffset) }
                let commands: WireJSON = .array([
                    .object(["id": .number(1), "command": .object(["type": .string("connect"), "presence": .object(["type": .string("presence"), "state": .string("foreground")])])]),
                    .object(["id": .number(2), "command": .object(subscription)]),
                    .object(["id": .number(3), "command": .object(["type": .string("subscribe"), "topic_id": .string("calpico-room-live:\(context.session.dot.roomID)")])])
                ])
                try await task.send(.data(try JSONEncoder().encode(commands)))
                let ping = Task { [weak task] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(20)); task?.sendPing { [weak task] error in
                            if error != nil { task?.cancel(with: .goingAway, reason: nil) }
                        } }
                        catch { task?.cancel(with: .goingAway, reason: nil); return }
                    }
                }
                defer { ping.cancel(); task.cancel(with: .goingAway, reason: nil) }
                while !Task.isCancelled, generation == active {
                    let message = try await task.receive()
                    let data: Data
                    switch message { case .string(let value): data = Data(value.utf8)
                    case .data(let value): data = value
                    @unknown default: continue }
                    guard data.count <= 4 * 1024 * 1024 else { throw DotChatError.unexpectedResponse }
                    try await checkIdentity(context.session.account)
                    guard generation == active else { return }
                    try await receiveLive(data)
                    failures = 0
                }
            } catch {
                if error is CancellationError || generation != active || Task.isCancelled { return }
                if let error = error as? DotChatError, error == .accountChanged || error == .authenticationRequired || error == .dotUnavailable {
                    emit(.connection(connectionStatus(for: error))); return
                }
                emit(.connection(.reconnecting)); setWorking(false)
                activityTracker = DotActivityTracker(); publishActivity()
                presenceTask?.cancel(); presenceTask = nil; presenceID = nil; presenceRevision = nil
                earlyActivity.removeAll()
                failures = min(failures + 1, 5)
                let backoff = min(pow(2.0, Double(failures)), 30) + Double.random(in: 0...1)
                let serverDelay = max(0, backendNotBefore?.timeIntervalSinceNow ?? 0)
                let deadline = Date.now.addingTimeInterval(max(backoff, serverDelay))
                do { try await wait(until: deadline, generation: active) } catch { return }
            }
        }
    }
    func receiveLive(_ data: Data) async throws {
        guard let context else { throw DotChatError.notConnected }
        let active = generation
        let frames = try JSONDecoder().decode(WireJSON.self, from: data).array
        var invalidate = false
        for frame in frames {
            guard generation == active else { throw CancellationError() }
            if frame["id"].int == 2 {
                guard frame["reply"]["topic_id"].string == "calpico-chatgpt-messaging" else { throw DotChatError.unexpectedResponse }
                messagingOffset = frame["reply"]["last_offset"].string ?? messagingOffset
                emit(.connection(.connected)); invalidate = true
                // A history refresh also recovers when the service provides no offsets.
                continue
            }
            if frame["id"].int == 3 {
                guard frame["reply"]["topic_id"].string == "calpico-room-live:\(context.session.dot.roomID)" else { continue }
                if presenceTask == nil {
                    presenceTask = Task { [weak self] in await self?.presenceLoop(context: context, generation: active) }
                }
                continue
            }
            let topic = frame["topic_id"].string
            if topic == "calpico-room-live:\(context.session.dot.roomID)" {
                let state = frame["payload"]["payload"]
                if state["version"].int == 1, state["room_id"].string == context.session.dot.roomID,
                   state["type"].string == "calpico-room-live-state", let id = state["subscription_id"].string {
                    if id == presenceID { applyActivity(state) }
                    else if earlyActivity.count < 16 { earlyActivity[id] = state }
                }
                continue
            }
            guard topic == "calpico-chatgpt-messaging" else { continue }
            if let offset = frame["offset"].string { messagingOffset = offset }
            let event = frame["payload"], payload = event["payload"]
            guard payload["room_id"].string == context.session.dot.roomID else { continue }
            switch event["type"].string {
            case "calpico-message-add":
                let raw = payload["message"]
                if let id = raw["id"].string, let date = raw["created_at"].string.flatMap(WireDates.parse),
                   let sender = raw["account_user_id"].string,
                   sender == context.session.user.id || sender == context.dotMemberID {
                    activityTracker.observe(Message(id: id, senderID: sender,
                        role: sender == context.session.user.id ? .user : .assistant, text: "", createdAt: date),
                        hideIndicator: payload["hide_indicator"].bool == true)
                    publishActivity()
                }
                if let wire = try? JSONDecoder().decode(WireMessage.self, from: JSONEncoder().encode(payload["message"])),
                   let message = try? wire.domain(viewerID: context.session.user.id, dotMemberID: context.dotMemberID) {
                    emit(.message(message))
                }
                invalidate = true
            case "calpico-message-update", "calpico-message-task-associated":
                if let id = payload["message_id"].string, DotURLPolicy.validID(id) { emit(.messageChanged(id)) }
                else { invalidate = true }
            case "calpico-room-metadata-update":
                invalidate = true
                _ = try? await refreshProfile()
            case "calpico-is-responding-heartbeat":
                if activityTracker.receive(payload, dotMemberID: context.dotMemberID, now: .now) { publishActivity() }
            default: break
            }
        }
        if invalidate { emit(.historyInvalidated) }
    }
    private func applyActivity(_ state: WireJSON) {
        guard let revision = state["revision"].int, presenceRevision == nil || revision > presenceRevision! else { return }
        presenceRevision = revision
        guard let thread = state["threads"].array.first, thread["stream_state"].string == "attached" else { setWorking(false); return }
        setWorking(thread["is_active"].bool == true)
    }
    private func presenceLoop(context: Context, generation active: Int) async {
        while !Task.isCancelled, generation == active {
            do {
                let credential = try await admittedCredential(matching: context.session.account)
                let url = DotURLPolicy.backend.appendingPathComponent("messaging/rooms/\(context.session.dot.roomID)/live")
                var request = URLRequest(url: url, timeoutInterval: 45)
                request.httpMethod = "POST"; request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.setValue("dotChat/0.1.0", forHTTPHeaderField: "User-Agent"); authorize(&request, credential: credential)
                let (bytes, response) = try await network.session.bytes(for: request)
                guard let response = response as? HTTPURLResponse else { throw DotChatError.unexpectedResponse }
                recordThrottle(response)
                try Self.validate(response)
                for try await line in bytes.lines {
                    if Task.isCancelled || generation != active { return }
                    guard line.hasPrefix("data:"), line.utf8.count <= 16_384,
                          let value = try? JSONDecoder().decode(WireJSON.self, from: Data(line.dropFirst(5).utf8)),
                          value["type"].string == "calpico-room-live-ready", value["version"].int == 1,
                          value["room_id"].string == context.session.dot.roomID, let id = value["subscription_id"].string else { continue }
                    try await checkIdentity(context.session.account)
                    presenceID = id; presenceRevision = nil
                    if let early = earlyActivity.removeValue(forKey: id) { applyActivity(early) }
                }
            } catch {
                if generation != active || Task.isCancelled { return }
            }
            guard generation == active, !Task.isCancelled else { return }
            presenceID = nil; presenceRevision = nil
            setWorking(false)
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
        }
    }
}
