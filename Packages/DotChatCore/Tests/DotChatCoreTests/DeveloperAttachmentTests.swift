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

extension DeveloperAttachmentTests {
    @Test func metadataSurvivesBareAcknowledgmentsAndHistoryRefresh() throws {
        let session = MockDotService.session
        let sent = UploadedAttachment(id: "file-1", name: "Retry.swift", mimeType: "text/plain", byteCount: 123)
        let file = PendingAttachment(localURL: temporary("swift"), uploaded: sent)
        let pending = PendingSend(text: "Try", attachments: [file])
        var snapshot = ConversationSnapshot(session: session, pendingSends: [pending])
        let content = #"{"attachments":[{"type":"file","file_id":"file-2","file":{"size_bytes":42}},{"type":"file","file_id":"file-1"}]}"#
        let attachments = try JSONDecoder().decode(WireContent.self, from: Data(content.utf8)).attachments
            .enumerated().map { $0.element.domain(messageID: "m", index: $0.offset) }
        let message = Message(id: "m", senderID: session.user.id, role: .user, text: "Try",
                              attachments: attachments, requestID: pending.id)
        for _ in 0..<2 {
            MessageReconciler.apply([message], to: &snapshot)
            let files = try #require(snapshot.messages.first?.attachments)
            #expect(files[0].name == "Attachment")
            #expect(files[0].byteCount == 42)
            #expect(files[1].name == "Retry.swift")
            #expect(files[1].mimeType == "text/plain")
            #expect(files[1].byteCount == 123)
            #expect(files[1].id == "m-1")
        }
    }
}
