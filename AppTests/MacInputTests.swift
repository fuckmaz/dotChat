import AppKit
import DotChatCore
import ServiceManagement
import Testing
@testable import dotChat

@MainActor
struct MacInputTests {
    @Test func serviceWaitsForStartupAndAppendsOnce() async throws {
        let model = ChatViewModel(isDemo: true)
        let input = MacDraftInput()
        let key = MockDotService.session.conversationKey
        #expect(input.queue("   ", for: key) == false)
        #expect(input.queue("  func run() {}", for: key))
        input.route(to: model)
        #expect(model.draft.isEmpty)
        await model.connect()
        model.draft = "Existing"
        model.openSearch()
        input.route(to: model)
        input.route(to: model)
        #expect(!model.showingSearch)
        #expect(model.draft == "Existing\n\n  func run() {}")
        #expect(model.snapshot?.pendingSends.isEmpty == true)
        await model.disconnect()
    }

    @Test func serviceDropsAnotherAccountsInput() async throws {
        let input = MacDraftInput()
        let model = ChatViewModel(isDemo: true)
        await model.connect()
        let key = try #require(model.session?.conversationKey)
        #expect(input.queue("secret", for: key))
        model.snapshot?.session.account.accountID = "another"
        input.route(to: model)
        model.snapshot?.session.account = key.account
        input.route(to: model)
        #expect(model.draft.isEmpty)
        await model.disconnect()
    }

    @Test func lockedConversationAcceptsNoExternalDraftChanges() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "requireConversationUnlock")
        let model = ChatViewModel(service: MockDotService(), cache: try ConversationCache.make(inMemory: true), defaults: defaults)
        model.snapshot = ConversationSnapshot(session: MockDotService.session)
        model.status = .connected
        let input = MacDraftInput()
        let key = MockDotService.session.conversationKey
        #expect(model.access.locked)
        #expect(input.queue("secret", for: key))
        input.route(to: model)
        #expect(model.draft.isEmpty)
        #expect(!model.canAcceptInput(for: key))
    }

    @Test func screenshotExportFlattensMarksAndCropsInTopLeftCoordinates() throws {
        let image = try #require(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        image.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        image.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        let original = try #require(image.makeImage())
        let edits = [
            ScreenshotEdit(tool: .redact, rect: CGRect(x: 2.3, y: 1.4, width: 2, height: 1)),
            ScreenshotEdit(tool: .highlight, rect: CGRect(x: 5, y: 1, width: 3, height: 2)),
            ScreenshotEdit(tool: .crop, rect: CGRect(x: 2, y: 1, width: 6, height: 4))
        ]
        let data = try #require(ScreenshotEdit.export(original, edits: edits))
        let output = try #require(NSBitmapImageRep(data: data))
        #expect(output.pixelsWide == 6)
        #expect(output.pixelsHigh == 4)
        let redacted = try #require(output.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
        #expect(redacted.alphaComponent == 1)
        #expect(redacted.redComponent == 0 && redacted.greenComponent == 0 && redacted.blueComponent == 0)
        let highlighted = try #require(output.colorAt(x: 4, y: 0)?.usingColorSpace(.sRGB))
        #expect(highlighted.redComponent > highlighted.blueComponent)
        let unmarked = try #require(output.colorAt(x: 0, y: 3)?.usingColorSpace(.sRGB))
        #expect(unmarked.blueComponent > 0.99)
    }

    @Test func screenshotIsDraftOnlyAndCannotSurviveReconnect() async throws {
        let context = try #require(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let png = try #require(ScreenshotEdit.export(image))
        let model = ChatViewModel(isDemo: true)
        let input = MacDraftInput()
        await model.connect()
        let key = try #require(model.session?.conversationKey)
        let shot = MacDraftInput.Screenshot(image: image, key: key, generation: model.generation)
        model.draft = "Existing draft"
        input.attach(png, screenshot: shot, to: model)
        let staged = try #require(model.draftAttachments.first)
        #expect(staged.localURL.lastPathComponent == "Screenshot.png")
        #expect(try Data(contentsOf: staged.localURL) == png)
        #expect(model.draft == "Existing draft")
        #expect(model.snapshot?.pendingSends.isEmpty == true)
        model.removeAttachment(staged.id)
        input.editing = shot
        await model.connect()
        input.route(to: model)
        #expect(input.editing == nil)
        input.attach(png, screenshot: shot, to: model)
        #expect(model.draftAttachments.isEmpty)
        await model.disconnect()
    }

    @Test func servicesMetadataMatchesHandler() throws {
        let providers = try #require(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        let provider = try #require(providers.first)
        #expect((provider["NSMenuItem"] as? [String: String])?["default"] == "Ask Dot")
        #expect((provider["NSSendTypes"] as? [String])?.contains(NSPasteboard.PasteboardType.string.rawValue) == true)
        let name = try #require(provider["NSMessage"] as? String)
        #expect(DotChatAppDelegate.instancesRespond(to: NSSelectorFromString(name + ":userData:error:")))
    }

    @Test func captureIsDisabledInDemo() async {
        let model = ChatViewModel(isDemo: true)
        await model.connect()
        let input = MacDraftInput()
        input.capture(in: model) { Issue.record("Capture must not show a window in demo.") }
        #expect(!input.capturing && input.editing == nil)
        await model.disconnect()
    }

    @Test func loginStatusReflectsSystemState() {
        #expect(LoginItemSettings.isRegistered(.enabled))
        #expect(LoginItemSettings.isRegistered(.requiresApproval))
        #expect(!LoginItemSettings.isRegistered(.notRegistered))
        #expect(!LoginItemSettings.isRegistered(.notFound))
    }
}
