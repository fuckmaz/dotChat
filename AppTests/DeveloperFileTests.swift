import AppKit
import DotChatCore
import SwiftUI
import Testing
@testable import dotChat

@Suite(.serialized) @MainActor
struct DeveloperFileTests {
    @Test func stagingPreservesValidFilesAndRejectsBinaryText() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Retry.swift")
        let invalid = root.appendingPathComponent("Binary.txt")
        let bytes = Data("func test() {\n    let x = 1\n    print(x)\n}\n".utf8)
        try bytes.write(to: source)
        try Data([0, 1, 2]).write(to: invalid)
        await model.addAttachments([source, invalid])
        #expect(model.draftAttachments.map(\.name) == ["Retry.swift"])
        let file = try #require(model.draftAttachments.first)
        #expect(try Data(contentsOf: file.localURL) == bytes)
        #expect(model.notice?.contains("UTF-8") == true)
        model.previewDraft(file.id)
        #expect(model.previewURL == file.localURL)
        model.removeAttachment(file.id)
        #expect(!FileManager.default.fileExists(atPath: file.localURL.path))
        await model.disconnect()
    }
}

extension DeveloperFileTests {
    @Test func previewUsesThreeLinesAndBoundsLongInput() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = "func retry() {\r\n  let x = 1\r\n  print(x)\r\n}\n"
        try Data(source.utf8).write(to: url)
        let sample = try #require(CodeSample.read(url))
        #expect(sample.lines == ["func retry() {", "  let x = 1", "  print(x)"])
        #expect(sample.byteCount == Int64(source.utf8.count))
        try Data(repeating: 65, count: 100_000).write(to: url)
        let long = try #require(CodeSample.read(url))
        #expect(long.lines.first!.count < 200)
        try (Data(repeating: 65, count: 8191) + Data("🌕".utf8)).write(to: url)
        #expect(CodeSample.read(url)?.byteCount == 8195)
        try Data([0, 0xff]).write(to: url)
        #expect(CodeSample.read(url) == nil)
        for width in [190.0, 250.0, 400.0] {
            let card = CodePreview(name: "An overly long name for a source code file.swift",
                                   byteCount: sample.byteCount, sample: sample, opening: false)
            let renderer = ImageRenderer(content: card)
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            let image = try #require(renderer.nsImage)
            #expect(image.size.width <= width)
            #expect((70...120).contains(image.size.height))
        }
    }

    @Test func syntaxAndSavePreserveUnicodeAndWhitespace() throws {
        let code = "\nlet café = \"🌕\" // hello\n  return 42\n\n"
        let highlighted = CodeSyntax.highlight(code, dark: false)
        #expect(highlighted.runs.count > 5)
        #expect(String(highlighted.characters) == code)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try CodeSyntax.write(code, to: url)
        #expect(try Data(contentsOf: url) == Data(code.utf8))
        #expect(CodeSyntax.filename("python") == "Code.py")
        #expect(CodeSyntax.filename("../../bad") == "Code.txt")
    }
}

extension DeveloperFileTests {
    @Test func sentSourceOpensAfterStagedCopyIsRemoved() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data("{\n  \"enabled\": true\n}\n".utf8)
        try bytes.write(to: url)
        await model.addAttachments([url])
        let staged = try #require(model.draftAttachments.first)
        model.send()
        for _ in 0..<100 where model.isSending { try await Task.sleep(for: .milliseconds(20)) }
        let rows = ConversationLibrary.entries(in: model.messages, tab: .files, query: "json", sort: .newest)
        let file = try #require(rows.first?.file)
        #expect(!FileManager.default.fileExists(atPath: staged.localURL.path))
        let sample = await model.loadCodeSample(file)
        #expect(sample?.lines == ["{", "  \"enabled\": true", "}"])
        await model.preview(file)
        let preview = try #require(model.previewURL)
        #expect(try Data(contentsOf: preview) == bytes)
        await model.disconnect()
        #expect(!FileManager.default.fileExists(atPath: preview.path))
    }
}

extension DeveloperFileTests {
    @Test func tenFileLimitAndNarrowWrapping() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).log")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("INFO Ready\n".utf8).write(to: url)
        await model.addAttachments(Array(repeating: url, count: 11))
        #expect(model.draftAttachments.count == 10)
        #expect(model.notice?.contains("10") == true)
        for file in model.draftAttachments { model.removeAttachment(file.id) }
        await model.disconnect()

        let code = String(repeating: "let café = 1234567 ", count: 12)
        let fence = String(repeating: "\u{60}", count: 3)
        let view = MarkdownMessageView(source: "\(fence)swift\n\(code)\n\(fence)")
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: 230, height: nil)
        let image = try #require(renderer.nsImage)
        #expect(image.size.width <= 230)
        #expect(image.size.height > 100)
    }
}

extension DeveloperFileTests {
    @Test func delayedDropProvidersCannotCrossConversationOrReleaseNewInput() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let composer = ComposerView(model: model)
        model.draft = "Private"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("let x = 1".utf8).write(to: url)
        let png = NSItemProvider(item: Data([1, 2, 3]) as NSData, typeIdentifier: "public.png")
        let file = NSItemProvider(object: url as NSURL)
        let original = try #require(model.fileAccess)
        #expect(composer.acceptDrops([png, file]))
        #expect(!model.canSend)
        // The provider callbacks hop to the main actor. Change accounts before
        // yielding the actor, just as a restored snapshot can during connect.
        var next = MockDotService.session
        next.account.accountID = "another-account"
        model.snapshot = ConversationSnapshot(session: next)
        model.draft = "Separate draft"
        #expect(model.canSend)
        #expect(model.fileAccess != original)
        let current = try #require(model.beginAttachmentInput())
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.draftAttachments.isEmpty)
        #expect(!model.canSend)
        await model.finishAttachmentInput(current)
        #expect(model.canSend)
        #expect(composer.acceptDrops([png, file]))
        for _ in 0..<100 where !model.canSend { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.canSend)
        #expect(Set(model.draftAttachments.map(\.name)) == Set(["Pasted image.png", url.lastPathComponent]))
        await model.disconnect()
    }

    @Test func stalePanelAndDropCannotWriteOnReconnectToSameAccount() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let origin = try #require(model.fileAccess)
        let input = try #require(model.beginAttachmentInput())
        await model.disconnect(clearView: false)
        #expect(model.fileAccess != origin)
        await model.connect()
        #expect(model.fileAccess?.key == origin.key)
        #expect(model.fileAccess?.session != origin.session)
        await model.finishAttachmentInput(input, png: Data([1]))
        #expect(model.draftAttachments.isEmpty)
        await model.disconnect()
        model.addPastedImage(Data([1]))
        #expect(model.draftAttachments.isEmpty)
    }
}

extension DeveloperFileTests {
    @Test func lockCycleCancelsAttachmentSaveEvenAfterUnlock() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = ConversationLock(defaults: defaults) { _ in true }
        await access.setEnabled(true)
        let service = MockDotService()
        let model = ChatViewModel(service: service, isDemo: true, defaults: defaults, access: access)
        await model.connect()
        let origin = try #require(model.fileAccess)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Retry.swift")
        let destination = root.appendingPathComponent("Saved.swift")
        let bytes = Data("let attempts = 3".utf8)
        try bytes.write(to: source)
        let attachment = try await service.upload(file: source) { _ in }.reference

        await model.saveAttachment(attachment) { _ in
            model.lockConversation()
            await access.unlock()
            return destination
        }
        let unlocked = try #require(model.fileAccess)
        #expect(unlocked.session == origin.session && unlocked.key == origin.key)
        #expect(unlocked.revision != origin.revision)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        model.lockConversation()
        await model.saveAttachment(attachment) { _ in
            Issue.record("A locked conversation must not open the save panel")
            return nil
        }
        await access.unlock()
        await model.saveAttachment(attachment) { _ in destination }
        #expect(try Data(contentsOf: destination) == bytes)
        await model.disconnect()
    }
}
