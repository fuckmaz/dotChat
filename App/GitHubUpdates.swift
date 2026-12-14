import AppKit
import CryptoKit
import Foundation
import Security
import SwiftUI

enum UpdateFailure: LocalizedError {
    case unpublished, metadata, signature, access, keychain, install, size, network
    var errorDescription: String? {
        switch self {
        case .unpublished: "Connected to GitHub. No stable release has been published yet."
        case .metadata: "The release is missing a matching signed Apple Silicon archive."
        case .signature: "The update signature is invalid. The app has not been changed."
        case .access: "No published release is accessible. For a private repository, check the token and its Contents read permission."
        case .keychain: "Couldn’t access the update token in Keychain."
        case .install: "Couldn’t install the update. Check that dotChat is in a writable Applications folder."
        case .size: "The download size is invalid."
        case .network: "Couldn’t reach GitHub Releases. Try again later."
        }
    }
}

struct GitHubRelease: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let id: Int64
        let name: String
        let size: Int
    }
    let tagName: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
    enum CodingKeys: String, CodingKey { case tagName = "tag_name", draft, prerelease, assets }

    func candidate(current: String) throws -> ReleaseUpdate? {
        guard !draft, !prerelease else { return nil }
        let version = tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
        func parts(_ value: String) throws -> [Int] {
            let components = value.components(separatedBy: ".")
            let numbers = components.compactMap { Int($0) }
            guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }), numbers.map(String.init) == components
            else { throw UpdateFailure.metadata }
            return numbers
        }
        guard try parts(current).lexicographicallyPrecedes(parts(version)) else { return nil }
        let filename = "dotChat-\(version)-macOS-arm64.zip"
        guard let zip = assets.first(where: { $0.name == filename }),
              let signature = assets.first(where: { $0.name == filename + ".sig" }),
              zip.id > 0, signature.id > 0, signature.size == 64,
              (1...104_857_600).contains(zip.size) else { throw UpdateFailure.metadata }
        return ReleaseUpdate(version: version, archive: zip, signature: signature)
    }
}

struct ReleaseUpdate: Sendable {
    let version: String
    let archive: GitHubRelease.Asset
    let signature: GitHubRelease.Asset

    static func verify(_ data: Data, signature: Data, key: Curve25519.Signing.PublicKey) throws {
        guard key.isValidSignature(signature, for: data) else { throw UpdateFailure.signature }
    }

    static func publicKey() throws -> Curve25519.Signing.PublicKey {
        guard let url = Bundle.main.url(forResource: "update-public-key", withExtension: "txt"),
              let data = Data(base64Encoded: try String(contentsOf: url, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)) else { throw UpdateFailure.signature }
        return try Curve25519.Signing.PublicKey(rawRepresentation: data)
    }

    static func validateDestination(_ app: URL, running: String) throws {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == "io.github.fuckmaz.dotchat",
              plist["CFBundleShortVersionString"] as? String == running,
              running != "0.0.0" else { throw UpdateFailure.install }
    }

    static func supportsSystem(_ minimum: String) -> Bool {
        let parts = minimum.components(separatedBy: ".")
        var numbers = parts.compactMap(Int.init)
        guard (1...3).contains(parts.count), numbers.map(String.init) == parts,
              numbers.allSatisfy({ $0 >= 0 }) else { return false }
        numbers += [0, 0]
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(
            majorVersion: numbers[0], minorVersion: numbers[1], patchVersion: numbers[2]))
    }

    // Only signed bytes reach ditto. The existing app remains in place until the final swap.
    func stage(_ data: Data, signature: Data, beside app: URL) throws -> URL {
        try Self.verify(data, signature: signature, key: Self.publicKey())
        let fm = FileManager.default
        let stage = app.deletingLastPathComponent().appendingPathComponent(".dotChat-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let zip = stage.appendingPathComponent("update.zip")
            try data.write(to: zip, options: .withoutOverwriting)
            func run(_ tool: String, _ arguments: [String]) throws {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { throw UpdateFailure.install }
            }
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, stage.path])
            try fm.removeItem(at: zip)
            let replacement = stage.appendingPathComponent("dotChat.app")
            let info = replacement.appendingPathComponent("Contents/Info.plist")
            guard let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == "io.github.fuckmaz.dotchat",
                  plist["CFBundleShortVersionString"] as? String == version,
                  plist["CFBundleIconName"] as? String == "dotChatMonochrome",
                  let minimum = plist["LSMinimumSystemVersion"] as? String, Self.supportsSystem(minimum),
                  Bundle(url: replacement)?.executableArchitectures?.contains(NSNumber(value: CPU_TYPE_ARM64)) == true,
                  plist["CFBundleExecutable"] as? String == "dotChat" else { throw UpdateFailure.metadata }
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", replacement.path])
            return replacement
        } catch {
            try? fm.removeItem(at: stage)
            throw error
        }
    }
}

// Release assets redirect to expiring signed URLs. Never forward the Keychain token.
final class ReleaseClient: NSObject, URLSessionTaskDelegate, Sendable {
    static let repository = "fuckmaz/dotChat"
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let url = request.url, url.scheme == "https",
              let host = url.host, host.hasSuffix(".githubusercontent.com") else { return nil }
        return URLRequest(url: url)
    }

    func fetch(_ asset: GitHubRelease.Asset? = nil, token: String?, list: Bool = false) async throws -> Data {
        let path = asset.map { "assets/\($0.id)" } ?? "latest"
        let base = "https://api.github.com/repos/\(Self.repository)/releases"
        let url = URL(string: list ? base + "?per_page=1" : base + "/" + path)!
        var request = URLRequest(url: url, timeoutInterval: 45)
        request.setValue(asset == nil ? "application/vnd.github+json" : "application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("dotChat-macOS", forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse else { throw UpdateFailure.network }
        if http.statusCode == 404, asset == nil, !list {
            // The latest endpoint uses 404 for both a private repo and an empty release list.
            _ = try await fetch(token: token, list: true)
            throw UpdateFailure.unpublished
        }
        if [401, 403, 404].contains(http.statusCode) { throw UpdateFailure.access }
        guard http.statusCode == 200 else { throw UpdateFailure.network }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, asset.map({ size == $0.size }) ?? (size <= 2_097_152) else { throw UpdateFailure.size }
        return try Data(contentsOf: file)
    }
}

enum UpdateCredential {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.fuckmaz.dotchat.releases",
         kSecAttrAccount as String: ReleaseClient.repository]
    }

    static func read() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data,
              let value = String(data: bytes, encoding: .utf8) else { throw UpdateFailure.keychain }
        return value
    }

    static func save(_ token: String?) throws {
        if let token {
            let values = [kSecValueData as String: Data(token.utf8)]
            var result = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            if result == errSecItemNotFound {
                var item = query
                item[kSecValueData as String] = Data(token.utf8)
                item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                result = SecItemAdd(item as CFDictionary, nil)
            }
            guard result == errSecSuccess else { throw UpdateFailure.keychain }
        } else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw UpdateFailure.keychain }
        }
    }
}

@MainActor @Observable
final class GitHubUpdates {
    static let shared = GitHubUpdates()
    static let preference = "checkGitHubReleases"
    nonisolated static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    private(set) var busy = false
    private(set) var message = ""
    var offer: ReleaseUpdate?
    var alertMessage: String?
    private var lastAttempt: Date?

    func setCredential(_ value: String?) {
        guard !busy else { return }
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.hasPrefix("github_pat_") || trimmed.contains(where: \.isWhitespace) {
            message = "Use a fine-grained GitHub token for this repository."
            return
        }
        do {
            try UpdateCredential.save(trimmed)
            lastAttempt = nil
            offer = nil
            message = trimmed == nil ? "Removed the saved token." : "Token saved in Keychain."
        } catch { message = error.localizedDescription }
    }

    func scheduledChecks(_ model: ChatViewModel) async {
        guard !model.isDemo else { return }
        while !Task.isCancelled {
            if !model.access.locked, !model.isSending,
               UserDefaults.standard.object(forKey: Self.preference) as? Bool ?? true,
               lastAttempt.map({ Date.now.timeIntervalSince($0) >= 86_400 }) ?? true {
                await check(model, manual: false)
            }
            do { try await Task.sleep(for: .seconds(3600)) } catch { return }
        }
    }

    func check(_ model: ChatViewModel, manual: Bool = true) async {
        guard !model.isDemo, !model.access.locked, !busy else { return }
        busy = true
        defer { busy = false }
        offer = nil
        message = "Checking GitHub Releases…"
        lastAttempt = .now
        do {
            let token = try await Task.detached(priority: .utility) { try UpdateCredential.read() }.value
            try Task.checkCancellation()
            let bytes = try await ReleaseClient().fetch(token: token)
            let release = try JSONDecoder().decode(GitHubRelease.self, from: bytes)
            let update = try release.candidate(current: GitHubUpdates.version)
            guard !model.access.locked, !Task.isCancelled else { message = ""; lastAttempt = nil; return }
            offer = update
            message = update.map { "Version \($0.version) is available." } ?? "dotChat is up to date."
        } catch {
            guard !model.access.locked, !Task.isCancelled else { message = ""; lastAttempt = nil; return }
            message = (error as? UpdateFailure ?? .network).localizedDescription
        }
        if manual, offer == nil, !model.access.locked, !Task.isCancelled { alertMessage = message }
    }

    func install(_ update: ReleaseUpdate, model: ChatViewModel) async {
        guard !busy, !model.isDemo, !model.access.locked, !model.isSending else { return }
        busy = true
        defer { busy = false }
        message = "Downloading and verifying dotChat \(update.version)…"
        let app = Bundle.main.bundleURL
        do {
            let staged = try await Task.detached(priority: .utility) {
                let client = ReleaseClient()
                let token = try UpdateCredential.read()
                let signature = try await client.fetch(update.signature, token: token)
                let bytes = try await client.fetch(update.archive, token: token)
                return try update.stage(bytes, signature: signature, beside: app)
            }.value
            guard !model.access.locked, !model.isSending, !model.isConnecting, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
                message = "Update paused. Check again when your chat is ready."
                return
            }
            try Self.swapAndRestart(app: app, staged: staged)
        } catch {
            message = (error as? UpdateFailure ?? .install).localizedDescription
            if !model.access.locked { alertMessage = message }
        }
    }

    nonisolated static let relaunchScript = """
    while kill -0 "$1" 2>/dev/null; do /bin/sleep 1; done
    "$4" "$2" && exit 0
    /bin/mv "$2" "$3.failed" || exit 1
    /bin/mv "$3" "$2" || { /bin/mv "$3.failed" "$2"; exit 1; }
    exec "$4" "$2"
    """

    private static func swapAndRestart(app: URL, staged: URL) throws {
        // Swap atomically on the same volume. Keep the old bundle for recovery.
        let fm = FileManager.default
        let folder = staged.deletingLastPathComponent()
        do { try ReleaseUpdate.validateDestination(app, running: Self.version) }
        catch { try? fm.removeItem(at: folder); throw UpdateFailure.install }
        guard renamex_np(staged.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            try? fm.removeItem(at: folder)
            throw UpdateFailure.install
        }
        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/bin/sh")
        let backup = folder.appendingPathComponent("previous.app.backup")
        do {
            try fm.moveItem(at: staged, to: backup)
            restart.arguments = ["-c", relaunchScript, "dotChat-update",
                                 String(ProcessInfo.processInfo.processIdentifier), app.path, backup.path, "/usr/bin/open"]
            try restart.run()
        } catch {
            let previous = fm.fileExists(atPath: backup.path) ? backup : staged
            _ = renamex_np(previous.path, app.path, UInt32(RENAME_SWAP))
            throw UpdateFailure.install
        }
        NSApp.terminate(nil)
    }
}

struct UpdateSettings: View {
    let model: ChatViewModel
    @AppStorage(GitHubUpdates.preference) private var automatic = true
    @State private var credential = ""
    private let updates = GitHubUpdates.shared
    var body: some View {
        Form {
            Section("dotChat \(GitHubUpdates.version)") {
                Toggle("Check automatically for new releases", isOn: $automatic)
                Text("Checks GitHub on launch and daily while running. You choose when to install a verified update and restart.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Check for Updates…") { Task { await updates.check(model) } }
                if !updates.message.isEmpty { Text(updates.message).font(.callout).textSelection(.enabled) }
            }
            Section("Private GitHub releases") {
                Text("Select only fuckmaz/dotChat and grant read access to Contents. Leave the token empty for a public repository.")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Create a fine-grained token", destination: URL(string: "https://github.com/settings/personal-access-tokens/new?name=dotChat%20Updates&target_name=fuckmaz&expires_in=90&contents=read")!)
                SecureField("GitHub token", text: $credential).textFieldStyle(.roundedBorder)
                HStack {
                    Button("Save in Keychain") { updates.setCredential(credential); credential = "" }
                        .disabled(credential.isEmpty)
                    Button("Forget Token") { updates.setCredential(nil); credential = "" }
                }
            }
        }.formStyle(.grouped)
        .disabled(model.isDemo || model.access.locked || updates.busy)
        .onDisappear { credential = "" }
    }
}

struct UpdateAlerts: ViewModifier {
    let model: ChatViewModel
    private let updates = GitHubUpdates.shared
    func body(content: Content) -> some View {
        content
            .alert("Software Update", isPresented: Binding(
                get: { !model.access.locked && (updates.alertMessage != nil || updates.offer != nil) },
                set: { if !$0 { updates.offer = nil; updates.alertMessage = nil } }
            )) {
                if let update = updates.offer {
                    Button("Install and Restart") { Task { await updates.install(update, model: model) } }
                        .disabled(model.isSending || model.isConnecting)
                    Button("Later", role: .cancel) {}
                } else { Button("OK", role: .cancel) {} }
            } message: {
                if let update = updates.offer {
                    Text("dotChat \(update.version) is available. Download, verify and restart to install it?")
                } else { Text(updates.alertMessage ?? "") }
            }
    }
}
