import Foundation
import Testing
@testable import DotChatCore

struct DeveloperAttachmentTests {
    private func temporary(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    @Test func sourceBytesAndNameSurviveLiveAndDemoUpload() async throws {
        let demo = MockDotService()
        _ = try await demo.connect()
        for ext in ["swift", "JSON", "yaml", "yml", "log", "py", "js", "ts", "rs", "sh", "go", "cpp"] {
            let url = temporary(ext)
            defer { try? FileManager.default.removeItem(at: url) }
            let source = Data("let text = \"Grüße 🌍\"\r\n".utf8)
            try source.write(to: url)
            let (bytes, name, mime) = try AttachmentPolicy.read(url)
            #expect(bytes == source)
            #expect(name == url.lastPathComponent)
            #expect(mime == "text/plain")
            let upload = try await demo.upload(file: url) { _ in }
            #expect(upload.mimeType == mime)
            #expect(upload.byteCount == Int64(bytes.count))
            let copy = try await demo.download(upload.reference)
            defer { try? FileManager.default.removeItem(at: copy) }
            #expect(try Data(contentsOf: copy) == source)
        }
    }

    @Test func malformedAndBinaryTextAreRejectedEvenPastPreview() async throws {
        let demo = MockDotService()
        _ = try await demo.connect()
        for ext in ["log", "json", "txt", "md", "csv", "swift"] {
            let url = temporary(ext)
            defer { try? FileManager.default.removeItem(at: url) }
            for bad in [Data([0]), Data([0xc3, 0x28]), Data([0x01, 0x02])] {
                try (Data(repeating: 65, count: 65536) + bad).write(to: url)
                #expect(throws: DotChatError.self) { try AttachmentPolicy.read(url) }
                await #expect(throws: DotChatError.self) { try await demo.upload(file: url) { _ in } }
            }
        }
    }

    @Test func emptyOversizeAndUnknownFilesAreRejected() throws {
        let url = temporary("swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data().write(to: url)
        #expect(throws: DotChatError.self) { try AttachmentPolicy.read(url) }
        try Data(repeating: 65, count: 20 * 1024 * 1024 + 1).write(to: url)
        #expect(throws: DotChatError.self) { try AttachmentPolicy.read(url) }
        let other = temporary("bin")
        defer { try? FileManager.default.removeItem(at: other) }
        try Data("Hello".utf8).write(to: other)
        #expect(throws: DotChatError.self) { try AttachmentPolicy.read(other) }
    }
}
