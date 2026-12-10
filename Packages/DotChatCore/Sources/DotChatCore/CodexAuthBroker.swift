import Foundation
import CryptoKit
import Security
import LocalAuthentication

struct CodexCredential: Sendable {
    let token: String
    let identity: AccountIdentity
    static func parse(token: String) throws -> CodexCredential {
        let fields = token.split(separator: ".")
        guard fields.count == 3 else { throw DotChatError.authenticationRequired }
        var payload = String(fields[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONDecoder().decode(WireJSON.self, from: data),
              let account = claims["https://api.openai.com/auth"]["chatgpt_account_id"].string,
              let user = claims["https://api.openai.com/auth"]["chatgpt_user_id"].string,
              !account.isEmpty, !user.isEmpty else { throw DotChatError.authenticationRequired }
        return CodexCredential(token: token, identity: AccountIdentity(accountID: account, userID: user))
    }
}
protocol CodexCredentialProviding: Sendable {
    func credential(refresh: Bool) async throws -> CodexCredential
    func beginLogin() async throws -> URL
    func close() async
}

/// Owns only a child app-server process; credentials remain managed by Codex.
/// Source: OpenAI Codex app-server protocol v1 GetAuthStatus and v2 account/login/start.
public actor CodexAuthBroker: CodexCredentialProviding {
    private let executablePath: String?
    private var rpc: CodexRPCClient?
    private var starting: Task<CodexRPCClient, any Error>?
    private var helperGeneration = 0
    private var lastStoreStamp: AuthStoreStamp?
    public init(executablePath: String? = nil) { self.executablePath = executablePath }

    public static func discoverExecutable(preferred: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL {
        var candidates = [preferred, environment["DOTCHAT_CODEX_PATH"], "/opt/homebrew/bin/codex", "/usr/local/bin/codex"].compactMap { $0 }
        candidates += (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/codex" }
        for path in candidates where path.hasPrefix("/") {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), !directory.boolValue,
               FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        throw DotChatError.missingCodex
    }
    private func client() async throws -> CodexRPCClient {
        if let rpc {
            let active = helperGeneration
            if await rpc.isRunning { return rpc }
            guard helperGeneration == active else { throw CancellationError() }
            self.rpc = nil
            await rpc.stop()
        }
        if let starting { return try await starting.value }
        let executable = try Self.discoverExecutable(preferred: executablePath)
        let openedGeneration = helperGeneration
        let task = Task<CodexRPCClient, any Error> {
            let client = CodexRPCClient(executable: executable)
            do {
                try await client.start()
                let _: WireJSON = try await client.request(method: "initialize", params: [
                    "clientInfo": .object(["name": .string("dotChat"), "title": .string("dotChat"), "version": .string("0.1.0")]),
                    "capabilities": .object(["experimentalApi": .bool(true)])
                ])
                try await client.notify(method: "initialized")
                return client
            } catch { await client.stop(); throw error }
        }
        starting = task
        do {
            let client = try await task.value
            guard helperGeneration == openedGeneration else { await client.stop(); throw CancellationError() }
            rpc = client; starting = nil
            return client
        } catch {
            if helperGeneration == openedGeneration { starting = nil }
            throw error
        }
    }
    func credential(refresh: Bool = false) async throws -> CodexCredential {
        // Codex caches normal managed authentication. Watch metadata for both
        // file and keychain storage; restart only our helper after external edits.
        // Keychain queries request attributes only, never credential bytes.
        let stamp = AuthStoreStamp.read()
        if let previous = lastStoreStamp, previous != stamp || !stamp.keychainKnown {
            await resetHelper()
        }
        lastStoreStamp = stamp
        let client = try await client()
        let response = try await client.request(method: "getAuthStatus", params: [
            "includeToken": .bool(true), "refreshToken": .bool(refresh)
        ])
        let finalStamp = AuthStoreStamp.read()
        if finalStamp != stamp {
            await resetHelper()
            lastStoreStamp = finalStamp
            // Reopen against the changed store once. A second simultaneous edit
            // fails closed and leaves the next explicit request to reconnect.
            let replacement = try await self.client()
            let current = try await replacement.request(method: "getAuthStatus", params: [
                "includeToken": .bool(true), "refreshToken": .bool(false)
            ])
            guard AuthStoreStamp.read() == finalStamp else { throw DotChatError.accountChanged }
            return try Self.decodeCredential(current)
        }
        lastStoreStamp = finalStamp
        return try Self.decodeCredential(response)
    }
    private static func decodeCredential(_ response: WireJSON) throws -> CodexCredential {
        guard response["requiresOpenaiAuth"].bool != false,
              response["authMethod"].string == "chatgpt",
              let token = response["authToken"].string, !token.isEmpty else { throw DotChatError.authenticationRequired }
        return try CodexCredential.parse(token: token)
    }
    public func beginLogin() async throws -> URL {
        let client = try await client()
        let result = try await client.request(method: "account/login/start", params: ["type": .string("chatgpt")])
        guard let value = result["authUrl"].string, let url = URL(string: value), url.scheme == "https",
              let host = url.host, host == "auth.openai.com" || host.hasSuffix(".openai.com") || host == "chatgpt.com" else {
            throw DotChatError.unexpectedResponse
        }
        return url
    }
    private func resetHelper() async {
        helperGeneration += 1
        let current = rpc; rpc = nil
        let task = starting; starting = nil; task?.cancel()
        await current?.stop()
    }
    public func close() async { await resetHelper(); lastStoreStamp = nil }
}

/// Metadata is sufficient to detect external login changes without copying
/// authentication files or asking Keychain for password/token data.
private struct AuthStoreStamp: Equatable, Sendable {
    struct File: Equatable, Sendable { let modified: Date?; let size: UInt64; let inode: UInt64 }
    let authFile: File?
    let configFile: File?
    let keychainModified: Date?
    let keychainKnown: Bool
    static func read() -> AuthStoreStamp {
        let environment = ProcessInfo.processInfo.environment
        let home = URL(fileURLWithPath: environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex").resolvingSymlinksInPath()
        func stamp(_ name: String) -> File? {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: home.appendingPathComponent(name).path) else { return nil }
            return File(modified: attributes[.modificationDate] as? Date,
                        size: (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
                        inode: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0)
        }
        // Matches Codex login/src/auth/storage.rs compute_store_key.
        let digest = SHA256.hash(data: Data(home.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let authenticationContext = LAContext()
        authenticationContext.interactionNotAllowed = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                  kSecAttrService as String: "Codex Auth",
                                  kSecAttrAccount as String: "cli|" + digest.prefix(16),
                                  kSecReturnAttributes as String: true,
                                  kSecReturnData as String: false,
                                  kSecMatchLimit as String: kSecMatchLimitOne,
                                  kSecUseAuthenticationContext as String: authenticationContext]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        let attributes = result as? [String: Any]
        return AuthStoreStamp(authFile: stamp("auth.json"), configFile: stamp("config.toml"),
                              keychainModified: attributes?[kSecAttrModificationDate as String] as? Date,
                              keychainKnown: status == errSecSuccess || status == errSecItemNotFound)
    }
}

/// Newline-delimited JSON-RPC with bounded responses, deadlines, and process ownership.
/// No response, stderr, or credential payload is logged or written to disk.
actor CodexRPCClient {
    private let executable: URL
    private let requestTimeout: Duration
    private var process: Process?
    private var stdin: FileHandle?
    private var stdout: FileHandle?
    private var reader: Task<Void, Never>?
    private var readContinuation: AsyncStream<Data>.Continuation?
    private var buffer = Data()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<WireJSON, any Error>] = [:]
    private var deadlines: [Int: Task<Void, Never>] = [:]
    init(executable: URL, requestTimeout: Duration = .seconds(25)) {
        self.executable = executable; self.requestTimeout = requestTimeout
    }
    var isRunning: Bool { process?.isRunning == true }
    func start() throws {
        guard process == nil else { return }
        let child = Process()
        child.executableURL = executable
        child.arguments = ["app-server", "--stdio", "-c", "analytics.enabled=false", "-c", "model_provider=\"openai\""]
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe(), output = Pipe()
        child.standardInput = input; child.standardOutput = output; child.standardError = FileHandle.nullDevice
        child.terminationHandler = { [weak self] _ in Task { await self?.processExited() } }
        do { try child.run() } catch { throw DotChatError.incompatibleCodex("Could not start its authentication helper.") }
        process = child; stdin = input.fileHandleForWriting; stdout = output.fileHandleForReading
        let handle = output.fileHandleForReading
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        readContinuation = continuation
        // read(upToCount:) can wait for the requested byte count on a pipe.
        // Read only signaled bytes, then serialize chunks through AsyncStream.
        handle.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty { continuation.finish() }
            else { continuation.yield(bytes) }
        }
        reader = Task.detached { [weak self] in
            for await bytes in stream {
                if Task.isCancelled { break }
                await self?.receive(bytes)
            }
            await self?.processExited()
        }
    }
    func request(method: String, params: [String: WireJSON]) async throws -> WireJSON {
        guard process?.isRunning == true else { throw DotChatError.transport("Codex authentication helper stopped. Reconnect to continue.") }
        nextID += 1
        let id = nextID
        let data = try JSONEncoder().encode(WireJSON.object([
            "id": .number(Double(id)), "method": .string(method), "params": .object(params)
        ])) + Data([10])
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                deadlines[id] = Task { [weak self, requestTimeout] in
                    do { try await Task.sleep(for: requestTimeout) } catch { return }
                    await self?.expire(id)
                }
                do { try stdin?.write(contentsOf: data) }
                catch { finish(id, result: .failure(DotChatError.transport("Could not communicate with Codex. Reconnect to continue."))) }
            }
        } onCancel: { Task { await self.cancel(id) } }
    }
    func notify(method: String) throws {
        let bytes = try JSONEncoder().encode(WireJSON.object(["method": .string(method)])) + Data([10])
        try stdin?.write(contentsOf: bytes)
    }
    private func receive(_ data: Data) {
        buffer.append(data)
        guard buffer.count <= 4 * 1024 * 1024 else { failAll(DotChatError.unexpectedResponse); return }
        while let boundary = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<boundary]); buffer.removeSubrange(...boundary)
            guard !line.isEmpty else { continue }
            guard let packet = try? JSONDecoder().decode(WireJSON.self, from: line) else {
                failAll(DotChatError.incompatibleCodex("Malformed authentication protocol response.")); continue
            }
            guard let id = packet["id"].int else { continue }
            if packet["error"] != .null {
                finish(id, result: .failure(DotChatError.incompatibleCodex("The authentication request was rejected.")))
            } else {
                finish(id, result: .success(packet["result"]))
            }
        }
    }
    private func finish(_ id: Int, result: Result<WireJSON, any Error>) {
        deadlines.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }
    private func expire(_ id: Int) {
        finish(id, result: .failure(DotChatError.transport("Codex authentication timed out. Reconnect to try again.")))
        stop()
    }
    private func cancel(_ id: Int) { finish(id, result: .failure(CancellationError())) }
    private func failAll(_ error: any Error) {
        for id in Array(pending.keys) { finish(id, result: .failure(error)) }
    }
    private func processExited() { failAll(DotChatError.transport("Codex authentication helper stopped. Reconnect to continue.")) }
    func stop() {
        stdout?.readabilityHandler = nil
        readContinuation?.finish(); readContinuation = nil
        reader?.cancel(); reader = nil
        try? stdin?.close(); stdin = nil
        if process?.isRunning == true { process?.terminate() }
        try? stdout?.close(); stdout = nil
        process = nil; buffer.removeAll()
        failAll(CancellationError())
    }
}
