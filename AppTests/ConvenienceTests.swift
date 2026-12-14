import AppKit
import DotChatCore
import SwiftUI
import Testing
@testable import dotChat

@Suite @MainActor struct ConvenienceTests {
    @Test func lockPersistsAndRejectsLateOrFailedAuthentication() async throws {
        let suite = "lock-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = ConversationLock(defaults: defaults) { _ in true }
        await access.setEnabled(true)
        #expect(access.enabled && !access.locked)
        let denied = ConversationLock(defaults: defaults) { _ in false }
        await denied.unlock()
        #expect(denied.locked && denied.error != nil)
        await denied.setEnabled(false)
        #expect(denied.enabled)
        var pending: CheckedContinuation<Bool, Never>?
        let suspended = ConversationLock(defaults: defaults) { _ in
            await withCheckedContinuation { pending = $0 }
        }
        let unlock = Task { await suspended.unlock() }
        while pending == nil { await Task.yield() }
        suspended.lock()
        pending?.resume(returning: true)
        await unlock.value
        #expect(suspended.locked && !suspended.checking)
        #expect(!ConversationLock(defaults: defaults, demo: true).enabled)
        access.lock()
        await access.unlock()
        #expect(!access.locked)
        await access.setEnabled(false)
        #expect(!ConversationLock(defaults: defaults).enabled)
    }

    @Test func lockingClosesPrivateSurfacesAndPreservesTheDraft() async throws {
        let suite = "lock-ui-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireConversationUnlock")
        let cache = try ConversationCache.make(inMemory: true)
        let model = ChatViewModel(service: MockDotService(), cache: cache, defaults: defaults)
        await model.start()
        model.draft = "Private draft"
        model.libraryTab = .files
        model.showingPrompts = true
        model.previewURL = URL(fileURLWithPath: "/tmp/example.pdf")
        model.openSearch()
        model.lockConversation()
        #expect(!model.canSend && !model.canPageHistory)
        #expect(!model.showingPrompts && !model.showingSearch)
        #expect(model.previewURL == nil && model.libraryTab == nil)
        #expect(model.draft == "Private draft")
        await model.disconnect()
    }

    @Test func promptsAreScopedValidatedEditableAndRemovable() throws {
        let suite = "prompts-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = PromptLibrary(defaults: defaults)
        library.selectConversation("one")
        var prompt = SavedPrompt(name: "weekly-summary", body: "Summarize this week.")
        library.save(prompt)
        #expect(!library.canSave(SavedPrompt(name: "WEEKLY-SUMMARY", body: "Duplicate")))
        #expect(!library.canSave(SavedPrompt(name: "/new", body: "Invalid name")))
        #expect(!library.canSave(SavedPrompt(name: "empty", body: " ")))
        #expect(library.matches("/Week") == [prompt])
        #expect(library.matches("first /week").isEmpty)
        prompt.body = "Updated"
        library.save(prompt)
        library.selectConversation("two")
        #expect(library.matches("/week").isEmpty)
        library.selectConversation("one")
        #expect(library.matches("/week") == [prompt])
        library.remove(prompt)
        library.selectConversation(nil)
        library.selectConversation("one")
        #expect(library.matches("/week").isEmpty)
    }

    @Test func highlightsAllMatchesAndPreservesLinks() {
        var value = AttributedString("Café ☕️ CAFE")
        value.link = URL(string: "https://example.com")
        let result = FindHighlight.apply(value, query: "cafe")
        #expect(result.runs.filter { $0.backgroundColor == .yellow }.count == 2)
        #expect(result.link == value.link)
        #expect(FindHighlight.apply(value, query: "") == value)
    }

    @Test func filesAndBookmarksSearchAndSort() {
        let pdf = AttachmentReference(id: "pdf", fileID: "pdf", name: "Zulu.pdf", mimeType: "application/pdf")
        let image = AttachmentReference(id: "png", fileID: "png", name: "Alpha.png", mimeType: "image/png")
        let first = Message(id: "1", senderID: "demo-dot", role: .assistant, text: "Café", attachments: [pdf, image],
                            createdAt: Date(timeIntervalSince1970: 1))
        let second = Message(id: "2", senderID: "demo-user", role: .user, text: "Another",
                             createdAt: Date(timeIntervalSince1970: 2))
        let messages = [first, second]
        let files = ConversationLibrary.entries(in: messages, tab: .files, query: "cafe", sort: .name)
        #expect(files.map(\.title) == ["Alpha.png", "Zulu.pdf"])
        #expect(ConversationLibrary.entries(in: messages, tab: .files, query: "image", sort: .name).count == 1)
        #expect(ConversationLibrary.entries(in: messages, tab: .saved, query: "Zulu", sort: .newest).count == 1)
        #expect(ConversationLibrary.entries(in: messages, tab: .saved, query: "", sort: .newest).first?.message.id == "2")
        #expect(ConversationLibrary.entries(in: messages, tab: .saved, query: "", sort: .oldest).first?.message.id == "1")
    }

    @Test func previewUsesStagedCopyAndEndsOnRemoval() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).txt")
        try Data("draft preview".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await model.addAttachments([url])
        let attachment = try #require(model.draftAttachments.first)
        model.previewDraft(attachment.id)
        #expect(model.previewURL == attachment.localURL)
        #expect(model.previewURL != url)
        model.removeAttachment(attachment.id)
        #expect(model.previewURL == nil)
        #expect(FileManager.default.fileExists(atPath: url.path))
        await model.disconnect()
    }
}
