import Foundation
import Testing
@testable import DotChatCore

private let fixtureIdentity = AccountIdentity(accountID: "test-account", userID: "test-human")
private let primaryJSON = #"{"profile":{"id":"test~dot","display_name":"Test Dot","avatar_url":"https://persistent.oaistatic.com/test.png","messaging_room_id":"test-room","scope":"personal"}}"#
private let roomJSON = #"{"id":"test-room","aeon_id":"test~dot","members":[{"account_user_id":"test-human","name":"Test User"},{"account_user_id":"test~dot-member","aeon_id":"test~dot","name":"Test Dot"}]}"#
private func messageJSON(request: UUID? = nil, sender: String = "test~dot-member", content: String = #"{"text":"Fixture","attachments":[]}"#) -> String {
    """
    {"id":"test-message","created_at":"2026-12-09T19:56:50.416460Z","updated_at":"2026-12-09T19:56:51Z","role":"user","account_user_id":"\(sender)","content":\(content),"request_id":\(request.map { "\"" + $0.uuidString.lowercased() + "\"" } ?? "null")}
    """
}
private actor FakeAuth: CodexCredentialProviding {
    var identity: AccountIdentity
    init(identity: AccountIdentity = fixtureIdentity) { self.identity = identity }
    func credential(refresh: Bool) async throws -> CodexCredential { CodexCredential(token: "fixture-token", identity: identity) }
    func beginLogin() async throws -> URL { URL(string: "https://auth.openai.com/test")! }
    func close() async {}
    func change(to identity: AccountIdentity) { self.identity = identity }
}
private enum FixtureReply: Sendable {
    case response(path: String, status: Int = 200, body: String, headers: [String: String] = [:])
    case lostAcknowledgment(path: String)
    var path: String { switch self { case .response(let path, _, _, _), .lostAcknowledgment(let path): path } }
}
private actor FixtureHTTP: DotHTTPClient {
    var replies: [FixtureReply]
    var requests: [URLRequest] = []
    var requestTimes: [ContinuousClock.Instant] = []
    var switchAfterRequest: (FakeAuth, AccountIdentity)?
    init(_ replies: [FixtureReply]) { self.replies = replies }
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        requestTimes.append(.now)
        guard !replies.isEmpty else { throw DotChatError.unexpectedResponse }
        let reply = replies.removeFirst()
        guard request.url?.path == reply.path else { throw DotChatError.unexpectedResponse }
        if let (auth, identity) = switchAfterRequest {
            switchAfterRequest = nil; await auth.change(to: identity)
        }
        switch reply {
        case .response(_, let status, let body, let headers):
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        case .lostAcknowledgment: throw URLError(.timedOut)
        }
    }
    func switchIdentity(afterNextRequest auth: FakeAuth, to identity: AccountIdentity) { switchAfterRequest = (auth, identity) }
    func captured() -> [URLRequest] { requests }
    func times() -> [ContinuousClock.Instant] { requestTimes }
}
private func connectedService(extra: [FixtureReply]) async throws -> (LiveDotService, FakeAuth, FixtureHTTP) {
    let auth = FakeAuth()
    let http = FixtureHTTP([.response(path: "/backend-api/tbo/primary", body: primaryJSON),
                            .response(path: "/backend-api/messaging/rooms/test-room", body: roomJSON)] + extra)
    let service = LiveDotService(auth: auth, http: http)
    _ = try await service.connect()
    return (service, auth, http)
}

@Suite("Native Dot transport", .serialized)
struct TransportTests {
    @Test func wireReactionsPreserveEmojiAndIgnoreMalformedOrForeignParticipants() throws {
        let raw = #"{"id":"reacted","created_at":"2026-12-13T12:00:00Z","account_user_id":"test-human","content":{"text":"Hello"},"reactions":{"test~dot-member":"👨‍👩‍👧‍👦","test-human":"👍🏽","stranger":"❤️","future":17}}"#
        let wire = try JSONDecoder().decode(WireMessage.self, from: Data(raw.utf8))
        let message = try wire.domain(viewerID: "test-human", dotMemberID: "test~dot-member")
        #expect(message.reactions == ["test~dot-member": "👨‍👩‍👧‍👦", "test-human": "👍🏽"])
        #expect(message.text == "Hello")
        for reactions in ["null", "{}", "17", #"{"test~dot-member":"","test-human":"bad\nreaction"}"#] {
            let json = #"{"id":"empty","created_at":"2026-12-13T12:00:00Z","content":{"text":"Readable"},"reactions":\#(reactions)}"#
            let decoded = try JSONDecoder().decode(WireMessage.self, from: Data(json.utf8))
            #expect(decoded.reactions.isEmpty)
            #expect(decoded.content.text == "Readable")
        }
    }

    @Test func liveMessageChangesIdentifyTheTargetAndIgnoreOtherRooms() async throws {
        let (service, _, _) = try await connectedService(extra: [])
        let stream = await service.events()
        let frames = #"[{"topic_id":"calpico-chatgpt-messaging","payload":{"type":"calpico-message-update","payload":{"room_id":"another-room","message_id":"private-other"}}},{"topic_id":"calpico-chatgpt-messaging","payload":{"type":"calpico-message-update","payload":{"room_id":"test-room","message_id":"older-reacted-message"}}}]"#
        try await service.receiveLive(Data(frames.utf8))
        var iterator = stream.makeAsyncIterator()
        guard case .messageChanged(let id) = await iterator.next() else { Issue.record("Expected targeted message change"); return }
        #expect(id == "older-reacted-message")
        await service.disconnect()
    }

    @Test func liveProgressRoutesInlineLabelsAndPartialReplyClearsThem() async throws {
        let (service, _, _) = try await connectedService(extra: [])
        let stream = await service.events()
        let frame = #"[{"topic_id":"calpico-chatgpt-messaging","payload":{"type":"calpico-is-responding-heartbeat","payload":{"room_id":"test-room","source":{"role":"user","account_user_id":"test~dot-member"},"typing":false,"tool_typing":true,"progress":{"request_id":"user-1","revision":1,"inline":{"text":"Searching files","emoji":"🔎"}}}}}]"#
        try await service.receiveLive(Data(frame.utf8))
        var iterator = stream.makeAsyncIterator()
        guard case .activity(let activity) = await iterator.next() else { Issue.record("Expected activity event"); return }
        #expect(activity?.text == "Searching files")
        #expect(activity?.kind == .tools)
        let reply = #"[{"topic_id":"calpico-chatgpt-messaging","payload":{"type":"calpico-message-add","payload":{"room_id":"test-room","hide_indicator":true,"message":{"id":"reply-1","created_at":"2026-12-10T18:00:00Z","account_user_id":"test~dot-member"}}}}]"#
        try await service.receiveLive(Data(reply.utf8))
        guard case .activity(let cleared) = await iterator.next() else { Issue.record("Expected cleared activity"); return }
        #expect(cleared == nil)
        await service.disconnect()
    }
    @Test func wireMapsParticipantIdentityInsteadOfRole() throws {
        let dot = try JSONDecoder().decode(WireMessage.self, from: Data(messageJSON().utf8))
        let user = try JSONDecoder().decode(WireMessage.self, from: Data(messageJSON(sender: "test-human").utf8))
        #expect(try dot.domain(viewerID: "test-human", dotMemberID: "test~dot-member").role == .assistant)
        #expect(try user.domain(viewerID: "test-human", dotMemberID: "test~dot-member").role == .user)
    }
    @Test func malformedAndUnknownAttachmentsPreserveConversation() throws {
        let content = #"{"text":"Still readable","attachments":[{"type":"file","file_id":"file-1","file":{"name":17,"mime_type":false}},{"type":"future_widget","payload":{}},17]}"#
        let wire = try JSONDecoder().decode(WireMessage.self, from: Data(messageJSON(content: content).utf8))
        let message = try wire.domain(viewerID: "test-human", dotMemberID: "test~dot-member")
        #expect(message.text == "Still readable")
        #expect(message.attachments.count == 3)
        #expect(message.attachments[0].fileID == "file-1")
        #expect(message.attachments[1].kind == .unsupported)
        #expect(message.attachments[2].kind == .unsupported)
    }
    @Test func contentlessSystemMessagesDoNotBreakHistory() throws {
        let data = Data(#"{"id":"system","created_at":"2026-12-09T19:56:50Z","role":"system"}"#.utf8)
        let wire = try JSONDecoder().decode(WireMessage.self, from: data)
        let message = try wire.domain(viewerID: "test-human", dotMemberID: "test~dot-member")
        #expect(message.role == .system)
        #expect(message.text.isEmpty)
    }
    @Test func crossAccountRoomRejected() throws {
        let room = try JSONDecoder().decode(WireRoom.self, from: Data(roomJSON.utf8))
        #expect(throws: DotChatError.accountChanged) { try room.participantIDs(dotID: "test~dot", expectedViewerID: "someone-else") }
        #expect(throws: DotChatError.accountChanged) { try room.participantIDs(dotID: "different-dot", expectedViewerID: "test-human") }
    }
    @Test func sendReusesImmutableIDAndRecoversLostAcknowledgment() async throws {
        let id = UUID()
        let (service, _, http) = try await connectedService(extra: [
            .lostAcknowledgment(path: "/backend-api/messaging/rooms/test-room/messages"),
            .response(path: "/backend-api/messaging/rooms/test-room/messages", body: "{\"items\":[\(messageJSON(request: id, sender: "test-human"))],\"prev_cursor\":null}")
        ])
        let message = try await service.send(text: "Fixture", attachments: [], requestID: id)
        #expect(message.requestID == id)
        let requests = await http.captured()
        let posts = requests.filter { $0.httpMethod == "POST" }
        #expect(posts.count == 1)
        let body = try JSONDecoder().decode(WireJSON.self, from: #require(posts.first?.httpBody))
        #expect(body["request_id"].string == id.uuidString.lowercased())
        #expect(body["idempotency_token"] == body["request_id"])
        await service.disconnect()
    }
    @Test func explicitRejectDoesNotBecomeUncertainOrPublishAgain() async throws {
        let (service, _, http) = try await connectedService(extra: [.response(path: "/backend-api/messaging/rooms/test-room/messages", status: 413, body: "{}")])
        do {
            _ = try await service.send(text: "Fixture", attachments: [], requestID: UUID())
            Issue.record("Expected definite attachment rejection")
        } catch DotChatError.invalidAttachment { /* A server rejection is not ambiguous delivery. */ }
        #expect(await http.captured().count == 3)
        await service.disconnect()
    }
    @Test func accountChangedBeforeRequestSendsNoOldAccountTraffic() async throws {
        let (service, auth, http) = try await connectedService(extra: [])
        await auth.change(to: AccountIdentity(accountID: "other-workspace", userID: "other-user"))
        await #expect(throws: DotChatError.accountChanged) { _ = try await service.history(before: nil) }
        #expect(await http.captured().count == 2)
        await service.disconnect()
    }
    @Test func accountChangedDuringResponseWithholdsContent() async throws {
        let (service, auth, http) = try await connectedService(extra: [
            .response(path: "/backend-api/messaging/rooms/test-room/messages", body: "{\"items\":[\(messageJSON())],\"prev_cursor\":null}")
        ])
        await http.switchIdentity(afterNextRequest: auth, to: AccountIdentity(accountID: "other", userID: "other"))
        await #expect(throws: DotChatError.accountChanged) { _ = try await service.history(before: nil) }
        await service.disconnect()
    }
    @Test func storageDownloadsReceiveNoChatGPTCredentials() async throws {
        let metadata = #"{"id":"file-1","mime_type":"application/pdf","name":"dotChat-test.pdf","download_url":"https://files.oaiusercontent.com/test?signature=fixture"}"#
        let (service, _, http) = try await connectedService(extra: [
            .response(path: "/backend-api/messaging/rooms/test-room/files/file-1", body: metadata),
            .response(path: "/test", body: "%PDF-1.4 fixture")
        ])
        let url = try await service.download(AttachmentReference(id: "attachment", fileID: "file-1", name: "Fixture"))
        let requests = await http.captured()
        let request = try #require(requests.last)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "ChatGPT-Account-Id") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect((try Data(contentsOf: url)).starts(with: Data("%PDF".utf8)))
        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
        await service.disconnect()
    }
    @Test func downloadAndAvatarURLPoliciesRejectUnsafeDestinations() throws {
        for input in ["http://files.oaiusercontent.com/a", "https://files.oaiusercontent.com.evil.example/a", "https://chatgpt.com/backend-api/tbo/primary", "//evil.example/a", "https://user:password@files.oaiusercontent.com/a"] {
            #expect(throws: (any Error).self) { try DotURLPolicy.downloadURL(input) }
        }
        #expect(try DotURLPolicy.downloadURL("https://files.oaiusercontent.com/a").authorized == false)
        #expect(try DotURLPolicy.downloadURL("https://chatgpt.com/backend-api/estuary/content?id=test").authorized)
        #expect(AvatarLoader.accepts(URL(string: "https://persistent.oaistatic.com/avatar.png")!))
        #expect(!AvatarLoader.accepts(URL(string: "file:///etc/passwd")!))
        #expect(!AvatarLoader.accepts(URL(string: "https://oaistatic.com.evil.example/a")!))
    }
    @Test func retryAfterParsesSecondsAndHTTPDateAndRejectsUnsafeNumbers() {
        let now = Date(timeIntervalSince1970: 0)
        #expect(RetryAfterPolicy.delay(" 1.5 ", now: now) == 1.5)
        #expect(RetryAfterPolicy.delay("Thu, 01 Jan 1970 00:00:10 GMT", now: now) == 10)
        #expect(RetryAfterPolicy.delay("Wed, 31 Dec 1969 23:59:50 GMT", now: now) == 0)
        for value in ["-1", "NaN", "inf", "-inf", "not-a-date", ""] {
            #expect(RetryAfterPolicy.delay(value, now: now) == nil)
        }
    }
    @Test func throttleWindowDelaysTheNextOrdinaryBackendRequest() async throws {
        let (service, _, http) = try await connectedService(extra: [
            .response(path: "/backend-api/messaging/rooms/test-room/messages", status: 429, body: "{}", headers: ["Retry-After": "0.2"]),
            .response(path: "/backend-api/messaging/rooms/test-room/messages", body: "{\"items\":[],\"prev_cursor\":null}")
        ])
        await #expect(throws: DotChatError.rateLimited(retryAfter: 0.2)) { _ = try await service.history(before: nil) }
        _ = try await service.history(before: nil)
        let times = await http.times()
        #expect(times.count == 4)
        #expect(times[2].duration(to: times[3]) >= .milliseconds(190))
        await service.disconnect()
    }
    @Test func tokenClaimsRequireAccountAndUser() throws {
        func token(_ claims: WireJSON) throws -> String {
            let data = try JSONEncoder().encode(claims)
            return "fixture." + data.base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_") + ".fixture"
        }
        let valid = try token(.object(["https://api.openai.com/auth": .object(["chatgpt_account_id": .string("account"), "chatgpt_user_id": .string("viewer")])]))
        #expect(try CodexCredential.parse(token: valid).identity == AccountIdentity(accountID: "account", userID: "viewer"))
        let invalid = try token(.object(["https://api.openai.com/auth": .object(["chatgpt_account_id": .string("account")])]))
        #expect(throws: DotChatError.authenticationRequired) { try CodexCredential.parse(token: invalid) }
    }
}

private final class FileDownloadFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let size = url.lastPathComponent == "large" ? 104_857_601 : 7
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Length": String(size)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("fixture".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func nativeDownloadChecksDeclaredSizeAndWritesTemporaryFile() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FileDownloadFixture.self]
    let client = DotURLSessionClient(configuration: configuration)
    let request = URLRequest(url: URL(string: "https://example.invalid/small")!)
    let (url, response) = try await client.downloadFile(for: request)
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(response.statusCode == 200)
    #expect(try Data(contentsOf: url) == Data("fixture".utf8))
    let oversized = URLRequest(url: URL(string: "https://example.invalid/large")!)
    await #expect(throws: DotChatError.invalidAttachment("This attachment is too large to preview.")) {
        _ = try await client.downloadFile(for: oversized)
    }
}

extension TransportTests {
    @Test func developerUploadValidatesBeforeHTTPAndSendsOriginalText() async throws {
        let (service, _, http) = try await connectedService(extra: [
            .response(path: "/backend-api/messaging/rooms/test-room/files", body: #"{"id":"file-7"}"#)
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).yaml")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([0, 1, 2]).write(to: url)
        await #expect(throws: DotChatError.self) { try await service.upload(file: url) { _ in } }
        #expect(await http.captured().count == 2)
        let text = "title: hello 🌍\r\n"
        try Data(text.utf8).write(to: url)
        let sent = try await service.upload(file: url) { _ in }
        #expect(sent.mimeType == "text/plain")
        #expect(sent.name == url.lastPathComponent)
        let requests = await http.captured()
        let body = try #require(requests.last?.httpBody)
        #expect(String(decoding: body, as: UTF8.self).contains("Content-Type: text/plain\r\n\r\n" + text))
        await service.disconnect()
    }
}
