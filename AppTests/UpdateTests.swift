import CryptoKit
import Foundation
import Testing
@testable import dotChat

@Suite struct UpdateTests {
    @Test func acceptsOnlyNewStableMatchingAssets() throws {
        let version = "0.1.30"
        let name = "dotChat-0.1.30-macOS-arm64.zip"
        let assets = [GitHubRelease.Asset(id: 1, name: name, size: 999),
                      GitHubRelease.Asset(id: 2, name: name + ".sig", size: 64)]
        func select(_ tag: String, _ items: [GitHubRelease.Asset], preview: Bool = false) throws -> ReleaseUpdate? {
            try GitHubRelease(tagName: tag, draft: false, prerelease: preview, assets: items)
                .candidate(current: "0.1.25")
        }
        #expect(try select("v" + version, assets)?.version == version)
        #expect(try select("0.1.25", assets) == nil)
        #expect(try select("0.1.9", assets) == nil)
        #expect(try select(version, assets, preview: true) == nil)
        #expect(throws: UpdateFailure.self) { try select("0.1.30-rc1", assets) }
        #expect(throws: UpdateFailure.self) { try select(version, [assets[0]]) }
        #expect(throws: UpdateFailure.self) { try select("1.0.0", assets) }
    }

    @Test func rejectsTamperedDownloads() throws {
        let key = Curve25519.Signing.PrivateKey()
        let bytes = Data("release".utf8)
        let signature = try key.signature(for: bytes)
        try ReleaseUpdate.verify(bytes, signature: signature, key: key.publicKey)
        #expect(throws: UpdateFailure.self) {
            try ReleaseUpdate.verify(bytes + Data([1]), signature: signature, key: key.publicKey)
        }
        #expect(throws: UpdateFailure.self) {
            try ReleaseUpdate.verify(bytes, signature: signature, key: Curve25519.Signing.PrivateKey().publicKey)
        }
    }
}

extension UpdateTests {
    @Test func rejectsStaleDestinationAndRestoresOnLaunchFailure() throws {
        let fm = FileManager.default
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = root.appendingPathComponent("dotChat.app")
        let info = app.appendingPathComponent("Contents/Info.plist")
        let backup = root.appendingPathComponent("previous.app.backup")
        try fm.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let plist = ["CFBundleIdentifier": "io.github.fuckmaz.dotchat", "CFBundleShortVersionString": "0.2.0"]
        try PropertyListEncoder().encode(plist).write(to: info)
        try ReleaseUpdate.validateDestination(app, running: "0.2.0")
        #expect(throws: UpdateFailure.self) { try ReleaseUpdate.validateDestination(app, running: "0.1.25") }
        #expect(!ReleaseUpdate.supportsSystem("999.0"))
        #expect(!ReleaseUpdate.supportsSystem("27.x"))
        try fm.moveItem(at: app, to: backup)
        try fm.createDirectory(at: app, withIntermediateDirectories: false)
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", GitHubUpdates.relaunchScript, "test", "99999999", app.path, backup.path, "/usr/bin/false"]
        try helper.run()
        helper.waitUntilExit()
        try ReleaseUpdate.validateDestination(app, running: "0.2.0")
        #expect(fm.fileExists(atPath: backup.path + ".failed"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["DOTCHAT_SIGNED_FIXTURE"] != nil))
    func packagedUpdateCanBeVerifiedAndStaged() throws {
        guard let path = ProcessInfo.processInfo.environment["DOTCHAT_SIGNED_FIXTURE"] else { return }
        let base = URL(fileURLWithPath: path)
        let bytes = try Data(contentsOf: base)
        let signature = try Data(contentsOf: base.appendingPathExtension("sig"))
        let archive = GitHubRelease.Asset(id: 1, name: "dotChat-0.1.24-macOS-arm64.zip", size: bytes.count)
        let sig = GitHubRelease.Asset(id: 2, name: archive.name + ".sig", size: signature.count)
        let expected = ProcessInfo.processInfo.environment["DOTCHAT_FIXTURE_VERSION"] ?? "0.1.24"
        let update = ReleaseUpdate(version: expected, archive: archive, signature: sig)
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("dotChat.app")
        let staged = try update.stage(bytes, signature: signature, beside: target)
        #expect(FileManager.default.fileExists(atPath: staged.appendingPathComponent("Contents/MacOS/dotChat").path))
        #expect(!FileManager.default.fileExists(atPath: target.path))
        let wrong = ReleaseUpdate(version: expected + ".1", archive: archive, signature: sig)
        #expect(throws: UpdateFailure.self) { try wrong.stage(bytes, signature: signature, beside: target) }
        print("Verified staged fixture and rejected signed version mismatch")
    }
}

extension UpdateTests {
    @Test func releaseRequestsAreAnonymous() throws {
        let metadata = ReleaseClient.request(for: nil)
        #expect(metadata.url?.absoluteString == "https://api.github.com/repos/fuckmaz/dotChat/releases/latest")
        let asset = ReleaseClient.request(for: .init(id: 42, name: "test.zip", size: 15))
        #expect(asset.url?.absoluteString == "https://api.github.com/repos/fuckmaz/dotChat/releases/assets/42")
        #expect(asset.value(forHTTPHeaderField: "Accept") == "application/octet-stream")
        for request in [metadata, asset] {
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(!request.httpShouldHandleCookies)
        }
    }

    // Only the explicit release smoke test contacts GitHub. All normal tests stay offline.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DOTCHAT_PUBLIC_RELEASE"] != nil))
    func verifiesPublishedArchiveWithoutCredentials() async throws {
        let version = try #require(ProcessInfo.processInfo.environment["DOTCHAT_PUBLIC_RELEASE"])
        let client = ReleaseClient()
        let metadata = try await client.fetch()
        let release = try JSONDecoder().decode(GitHubRelease.self, from: metadata)
        let candidate = try #require(try release.candidate(current: "0.0.0"))
        try #require(candidate.version == version)
        #expect(try release.candidate(current: version) == nil)
        let signature = try await client.fetch(candidate.signature)
        let archive = try await client.fetch(candidate.archive)
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let staged = try candidate.stage(archive, signature: signature, beside: root.appendingPathComponent("dotChat.app"))
        try ReleaseUpdate.validateDestination(staged, running: version)
        print("Verified public release \(version) without authentication")
    }
}

extension UpdateTests {
    @Test func retriesOnlyTransientNetworkFailuresOnce() async throws {
        var attempts = 0
        let recovered = try await ReleaseClient.retryTransfer(delay: .zero) {
            attempts += 1
            if attempts == 1 { throw URLError(.timedOut) }
            return Data([42])
        }
        #expect(attempts == 2 && recovered == Data([42]))
        for (error, expected) in [(URLError(.networkConnectionLost) as any Error, 2),
                                  (URLError(.secureConnectionFailed), 2),
                                  (URLError(.serverCertificateUntrusted), 1),
                                  (URLError(.serverCertificateHasBadDate), 1),
                                  (UpdateFailure.unavailable, 1), (UpdateFailure.rateLimit, 1),
                                  (UpdateFailure.signature, 1), (CancellationError(), 1)] {
            attempts = 0
            do {
                _ = try await ReleaseClient.retryTransfer(delay: .zero) {
                    attempts += 1
                    throw error
                }
                Issue.record("The transfer should have failed")
            } catch {
                #expect(attempts == expected)
            }
        }
    }
}
