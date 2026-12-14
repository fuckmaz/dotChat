import AppKit
import SwiftUI
import Testing
import DotChatCore
@testable import dotChat

/// These checks call the app's own native view directly. They neither post
/// system keyboard events nor read or change the user's general pasteboard.
@Suite("Native composer components", .serialized)
@MainActor
struct ComposerAcceptanceTests {
    @Test func slashMenuInsertsAnEditablePromptWithoutSending() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let model = harness.model
        let count = model.messages.count
        model.draft = "/"
        try await harness.settle { harness.editor.string == "/" }
        harness.editor.keyDown(with: try keyEvent(keyCode: 125, window: harness.window))
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, window: harness.window))
        let expected = model.prompts.prompts[1].body
        try await harness.settle { harness.editor.string == expected }
        #expect(model.draft == expected)
        #expect(harness.editor.selectedRange().location == expected.utf16.count)
        model.draft = "/pla"
        try await harness.settle { harness.editor.string == "/pla" }
        harness.editor.keyDown(with: try keyEvent(keyCode: 48, window: harness.window))
        #expect(model.draft == model.prompts.prompts[2].body)
        model.draft = "/sum"
        try await harness.settle { harness.editor.string == "/sum" }
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, modifiers: .command, window: harness.window))
        #expect(model.draft == model.prompts.prompts[0].body)
        #expect(!model.isSending && model.messages.count == count)
        await model.disconnect()
    }

    @Test func returnCannotSplitAnAttachmentBatch() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let model = harness.model
        model.draft = "Send together"
        try await harness.settle { harness.editor.string == model.draft }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("func run() {}".utf8).write(to: file)
        harness.editor.sendWithCommandReturn = false
        harness.editor.onFiles?([file, file, file])
        #expect(!model.canSend)
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, window: harness.window))
        #expect(model.draft == "Send together")
        #expect(!model.isSending)
        try await harness.settle { model.draftAttachments.count == 3 && model.canSend }
        #expect(model.snapshot?.pendingSends.isEmpty == true)
        await model.disconnect()
    }

    @Test func returnAndKeypadReturnSendWithoutInsertingNewlines() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        var sends = 0
        harness.editor.onSend = { sends += 1 }
        harness.editor.string = "Ready to send"
        for keyCode: UInt16 in [36, 76] {
            harness.editor.keyDown(with: try keyEvent(keyCode: keyCode, window: harness.window))
        }
        #expect(sends == 2)
        #expect(harness.editor.string == "Ready to send")
        await harness.model.disconnect()
    }

    @Test func commandReturnModeLetsReturnInsertNewlinesAndCommandReturnSend() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        var sends = 0
        harness.editor.sendWithCommandReturn = true
        harness.editor.onSend = { sends += 1 }
        harness.editor.string = "First line"
        harness.editor.setSelectedRange(NSRange(location: 10, length: 0))
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, window: harness.window))
        #expect(harness.editor.string == "First line\n")
        #expect(sends == 0)
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, modifiers: .command, window: harness.window))
        #expect(sends == 1)
        await harness.model.disconnect()
    }

    @Test func shiftReturnInsertsANewlineWithoutSending() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        var sends = 0
        harness.editor.onSend = { sends += 1 }
        harness.editor.string = "First line"
        harness.editor.setSelectedRange(NSRange(location: harness.editor.string.utf16.count, length: 0))
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, modifiers: .shift, window: harness.window))
        #expect(sends == 0)
        #expect(harness.editor.string == "First line\n")
        #expect(harness.model.draft == harness.editor.string)
        await harness.model.disconnect()
    }

    @Test func returnDuringMarkedTextDoesNotSend() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        var sends = 0
        harness.editor.onSend = { sends += 1 }
        harness.editor.setMarkedText("候補", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(harness.editor.hasMarkedText())
        // Without a running input method, AppKit interprets this synthetic
        // event itself. It proves send suppression, not candidate confirmation.
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, window: harness.window))
        #expect(sends == 0)
        await harness.model.disconnect()
    }

    @Test func unrelatedSwiftUIUpdatePreservesActiveMarkedText() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        harness.editor.setMarkedText("候補", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(harness.editor.hasMarkedText())
        harness.model.focusRequest = UUID()
        for _ in 0..<10 { harness.host.view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(10)) }
        #expect(harness.editor.hasMarkedText())
        #expect(harness.editor.string == "候補")
        harness.editor.insertText("候補", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!harness.editor.hasMarkedText())
        #expect(harness.model.draft == "候補")
        var sends = 0
        harness.editor.onSend = { sends += 1 }
        harness.editor.keyDown(with: try keyEvent(keyCode: 36, window: harness.window))
        #expect(sends == 1)
        #expect(harness.editor.string == "候補")
        await harness.model.disconnect()
    }

    @Test func readingSizeChangePreservesMarkedTextAndAppliesAfterCommit() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        harness.editor.setMarkedText("候補", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.host.rootView = AnyView(ComposerView(model: harness.model).environment(\.chatBodyFontSize, 20))
        for _ in 0..<10 { harness.host.view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(10)) }
        #expect(harness.editor.hasMarkedText())
        #expect(harness.editor.string == "候補")
        #expect(harness.editor.font?.pointSize == 14)
        harness.editor.insertText("候補", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await harness.settle { harness.editor.font?.pointSize == 20 }
        #expect(harness.model.draft == "候補")
        #expect(!harness.editor.hasMarkedText())
        await harness.model.disconnect()
    }

    @Test func explicitDraftReplacementOverridesMarkedText() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        harness.editor.setMarkedText("候補", selectedRange: NSRange(location: 2, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.model.draft = "Restored draft"
        try await harness.settle { harness.editor.string == "Restored draft" }
        #expect(!harness.editor.hasMarkedText())
        await harness.model.disconnect()
    }

    @Test func conversationChangeDiscardsUncommittedComposition() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        harness.editor.setMarkedText("Private candidate", selectedRange: NSRange(location: 17, length: 0),
                                     replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(harness.model.draft.isEmpty)
        var next = MockDotService.session
        next.account.accountID = "other-workspace"
        next.dot.roomID = "other-room"
        harness.model.snapshot = ConversationSnapshot(session: next)
        try await harness.settle {
            guard let editor: ComposerTextView = ComposerHarness.descendant(of: harness.host.view) else { return false }
            return editor !== harness.editor && editor.string.isEmpty && !editor.hasMarkedText()
        }
        #expect(harness.model.draft.isEmpty)
        await harness.model.disconnect()
    }

    @Test func hostedEditorHasNativeAccessibilityAndFocusWiring() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        #expect(harness.editor.accessibilityLabel() == "Message")
        #expect(harness.editor.accessibilityIdentifier() == "messageComposer")
        #expect(harness.editor.accessibilityRole() == .textArea)
        #expect(harness.window.firstResponder === harness.editor)
        #expect(!harness.editor.isRichText)
        #expect(harness.editor.textContainer?.widthTracksTextView == true)
        #expect(harness.editor.font?.pointSize == 14)
        await harness.model.disconnect()
    }

    @Test func multilineEditorGrowsThenScrollsWithoutTruncatingDraft() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let scroll = try #require(harness.editor.enclosingScrollView)
        let initialHeight = scroll.frame.height
        harness.model.draft = (1...35).map { "Line \($0) remains editable." }.joined(separator: "\n")
        harness.model.draftChanged()
        try await harness.settle { harness.editor.string == harness.model.draft && scroll.frame.height > initialHeight }
        #expect(scroll.frame.height <= 153)
        #expect(harness.editor.string == harness.model.draft)
        #expect(scroll.hasVerticalScroller)
        #expect(harness.editor.isVerticallyResizable)
        await harness.model.disconnect()
    }

    @Test func fileURLsTakePriorityOverImageRepresentations() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dotchat-paste-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = folder.appendingPathComponent("Fixture.png")
        try imageBytes(type: .png).write(to: fixture)
        #expect(board.writeObjects([fixture as NSURL]))
        board.addTypes([.png, .tiff], owner: nil)
        board.setData(try imageBytes(type: .png), forType: .png)
        board.setData(try imageBytes(type: .tiff), forType: .tiff)
        var files: [URL] = []
        var images = 0
        harness.editor.onFiles = { files = $0 }
        harness.editor.onImage = { _ in images += 1 }
        #expect(harness.editor.pasteAttachment(from: board))
        #expect(files == [fixture])
        #expect(images == 0)
        await harness.model.disconnect()
    }

    @Test func pngTakesPriorityOverTiffWithoutChangingText() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.png, .tiff], owner: nil)
        let png = try imageBytes(type: .png)
        board.setData(png, forType: .png)
        board.setData(try imageBytes(type: .tiff), forType: .tiff)
        var received: Data?
        harness.editor.onImage = { received = $0 }
        harness.editor.string = "Keep this draft"
        #expect(harness.editor.pasteAttachment(from: board))
        #expect(received == png)
        #expect(harness.editor.string == "Keep this draft")
        await harness.model.disconnect()
    }

    @Test func tiffIsConvertedToPngForImageAttachment() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.tiff], owner: nil)
        board.setData(try imageBytes(type: .tiff), forType: .tiff)
        var received: Data?
        harness.editor.onImage = { received = $0 }
        #expect(harness.editor.pasteAttachment(from: board))
        let data = try #require(received)
        #expect(data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        #expect(NSBitmapImageRep(data: data)?.pixelsWide == 2)
        #expect(NSBitmapImageRep(data: data)?.pixelsHigh == 2)
        await harness.model.disconnect()
    }

    @Test func plainTextFallsThroughAndNativeSelectionReadPreservesMultilineText() async throws {
        let harness = try await ComposerHarness.make()
        defer { harness.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Line one\nLine two", forType: .string)
        var attachmentCallbacks = 0
        harness.editor.onFiles = { _ in attachmentCallbacks += 1 }
        harness.editor.onImage = { _ in attachmentCallbacks += 1 }
        #expect(!harness.editor.pasteAttachment(from: board))
        #expect(attachmentCallbacks == 0)
        harness.editor.string = "Keep OLD suffix"
        harness.editor.setSelectedRange(NSRange(location: 5, length: 3))
        // NSTextView.h documents readSelection(from:type:) for custom private
        // pasteboard reads. Shipping paste still calls the untouched super.paste.
        #expect(harness.editor.readSelection(from: board, type: .string))
        #expect(harness.editor.string == "Keep Line one\nLine two suffix")
        await harness.model.disconnect()
    }

    private func keyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r",
                                     isARepeat: false, keyCode: keyCode))
    }

    private func imageBytes(type: NSBitmapImageRep.FileType) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let blue = NSColor(deviceRed: 0.1, green: 0.4, blue: 0.9, alpha: 1)
        for x in 0..<2 { for y in 0..<2 { bitmap.setColor(blue, atX: x, y: y) } }
        return try #require(bitmap.representation(using: type, properties: [:]))
    }
}

@MainActor
private struct ComposerHarness {
    let model: ChatViewModel
    let window: NSWindow
    let host: NSHostingController<AnyView>
    let editor: ComposerTextView

    static func make() async throws -> ComposerHarness {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.connect()
        let host = NSHostingController(rootView: AnyView(ComposerView(model: model).environment(\.chatBodyFontSize, 14)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 220),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        host.view.frame = NSRect(x: 0, y: 0, width: 650, height: 220)
        for _ in 0..<100 {
            host.view.layoutSubtreeIfNeeded()
            if let editor: ComposerTextView = descendant(of: host.view) {
                let harness = ComposerHarness(model: model, window: window, host: host, editor: editor)
                try await harness.settle { window.firstResponder === editor }
                return harness
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        window.close()
        throw ComposerTestError.editorNotHosted
    }

    func settle(until ready: () -> Bool) async throws {
        for _ in 0..<100 {
            host.view.layoutSubtreeIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Native composer did not reach the expected layout or focus state")
    }

    func close() { window.close() }

    static func descendant<T: NSView>(of view: NSView) -> T? {
        if let result = view as? T { return result }
        for child in view.subviews { if let result: T = descendant(of: child) { return result } }
        return nil
    }
}

private enum ComposerTestError: Error { case editorNotHosted }
