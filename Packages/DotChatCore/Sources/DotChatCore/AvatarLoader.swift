import Foundation
import CryptoKit
import ImageIO

/// Fetches avatar images through a separate credential-free session. Disk keys
/// are hashes of URLs; signed asset URLs and user identities are never logged.
public actor AvatarLoader {
    public static let shared = AvatarLoader()
    private let session: URLSession
    private let cacheDirectory: URL
    private var memory: [URL: Data] = [:]
    private var pending: [URL: Task<Data, any Error>] = [:]
    private let byteLimit = 8 * 1024 * 1024
    public init(cacheDirectory: URL? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration, delegate: DotNoRedirectDelegate(), delegateQueue: nil)
        self.cacheDirectory = cacheDirectory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.fuckmaz.dotchat/Avatars", isDirectory: true)
    }
    public func data(for url: URL) async throws -> Data {
        guard Self.accepts(url) else { throw DotChatError.unexpectedResponse }
        if let value = memory[url] { return value }
        if let task = pending[url] { return try await task.value }
        let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let destination = cacheDirectory.appendingPathComponent(key)
        let task = Task { [session, byteLimit, cacheDirectory] in
            if let attributes = try? destination.resourceValues(forKeys: [.fileSizeKey]),
               let size = attributes.fileSize, size > 0, size <= byteLimit,
               let cached = try? Data(contentsOf: destination), Self.validImage(cached) { return cached }
            var request = URLRequest(url: url)
            request.setValue("image/avif,image/webp,image/png,image/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("https://chatgpt.com/", forHTTPHeaderField: "Referer")
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15 dotChat/0.1.0", forHTTPHeaderField: "User-Agent")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  response.expectedContentLength <= byteLimit else { throw DotChatError.unexpectedResponse }
            var value = Data()
            for try await byte in bytes {
                guard value.count < byteLimit else { throw DotChatError.unexpectedResponse }
                value.append(byte)
            }
            guard Self.validImage(value) else { throw DotChatError.unexpectedResponse }
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? value.write(to: destination, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            return value
        }
        pending[url] = task
        do {
            let value = try await task.value
            pending.removeValue(forKey: url)
            // Bound memory independently of the on-disk cache.
            if memory.count >= 32 { memory.removeAll(keepingCapacity: true) }
            memory[url] = value
            return value
        } catch { pending.removeValue(forKey: url); throw error }
    }
    static func accepts(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        let domains = ["chatgpt.com", "oaistatic.com", "oaiusercontent.com", "openai.com", "googleusercontent.com", "gravatar.com", "auth0.com"]
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    private nonisolated static func validImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 16_777_216 else { return false }
        return true
    }
    public func clearCache() {
        for task in pending.values { task.cancel() }
        pending.removeAll(); memory.removeAll()
        try? FileManager.default.removeItem(at: cacheDirectory)
    }
}
