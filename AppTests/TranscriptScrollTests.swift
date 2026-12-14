import AppKit
import DotChatCore
import SwiftUI
import Testing
@testable import dotChat

@Suite @MainActor struct TranscriptScrollTests {
    @Test func transcriptFollowsGrowthUntilScrolledAway() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        func reply(_ index: Int) -> Message {
            Message(id: "reply-\(index)", senderID: "demo-dot", role: .assistant,
                    text: "Reply \(index)", createdAt: Date(timeIntervalSince1970: Double(index)))
        }
        model.snapshot?.messages = (0..<25).map(reply)
        let host = NSHostingController(rootView: ChatView(model: model).environment(\.opaqueChatControls, true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 500),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = host
        func settle() async throws {
            host.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(270))
            host.view.layoutSubtreeIfNeeded()
        }
        try await settle()
        func scrollViews(in view: NSView) -> [NSScrollView] {
            let own = (view as? NSScrollView).map { [$0] } ?? []
            return own + view.subviews.flatMap { scrollViews(in: $0) }
        }
        let scroll = try #require(scrollViews(in: host.view).max { $0.frame.height < $1.frame.height })
        let document = try #require(scroll.documentView)
        var bottomGap: CGFloat {
            document.bounds.height - scroll.documentVisibleRect.maxY + scroll.contentInsets.bottom
        }
        #expect(abs(bottomGap) < 3)

        // Same ID, different height. Neither an edit nor a growing draft should pause following.
        model.snapshot?.messages[24].text += String(repeating: "\nMore text in this reply.", count: 18)
        try await settle()
        #expect(abs(bottomGap) < 3)
        #expect(model.isNearBottom)
        model.snapshot?.messages.append(reply(25))
        try await settle()
        #expect(abs(bottomGap) < 3)
        model.draft = String(repeating: "A draft line.\n", count: 6)
        try await settle()
        #expect(abs(bottomGap) < 3)
        model.draft = ""
        try await settle()
        #expect(abs(bottomGap) < 3)

        // Deliver a wheel event to the transcript only, without moving the system pointer.
        func wheel(_ delta: Int32) throws {
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                          wheel1: delta, wheel2: 0, wheel3: 0))
            scroll.scrollWheel(with: try #require(NSEvent(cgEvent: cg)))
        }
        try wheel(60)
        try await settle()
        #expect(bottomGap > 30)
        #expect(!model.isNearBottom)
        let pausedY = scroll.documentVisibleRect.minY
        model.snapshot?.messages.append(reply(26))
        try await settle()
        #expect(abs(scroll.documentVisibleRect.minY - pausedY) < 3)
        try wheel(-300)
        try await settle()
        #expect(abs(bottomGap) < 3)
        #expect(model.isNearBottom)
        model.snapshot?.messages.append(reply(27))
        try await settle()
        #expect(abs(bottomGap) < 3)

        model.openSearch()
        model.searchText = "Reply 10"
        try await settle()
        #expect(bottomGap > 300)
        model.snapshot?.messages.append(reply(28))
        try await settle()
        #expect(bottomGap > 300)
        model.closeSearch()
        try await settle()
        #expect(abs(bottomGap) < 3)

        model.jumpToMessage("reply-6")
        try await settle()
        #expect(bottomGap > 300)
        #expect(!model.isNearBottom)
        model.draft = "A quick note"
        #expect(model.canSend)
        model.send()
        try await settle()
        #expect(bottomGap > 300)
        #expect(!model.isNearBottom)
        model.jumpToLatest()
        // Wait for the synthetic service's reply and the activity indicator to settle.
        for _ in 0..<100 where model.messages.last?.role != .assistant || model.isWorking {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.messages.last?.role == .assistant)
        try await settle()
        #expect(abs(bottomGap) < 3)
        #expect(model.isNearBottom)

        model.snapshot?.messages = [reply(0)]
        try await settle()
        #expect(model.isNearBottom)
        model.snapshot?.messages = (0..<40).map(reply)
        try await settle()
        #expect(abs(bottomGap) < 3)
        window.setContentSize(NSSize(width: 720, height: 620))
        try await settle()
        #expect(abs(bottomGap) < 3)
        await model.disconnect()
    }

    @Test func narrowingShortChatFollowsAfterTextRewraps() async throws {
        let model = ChatViewModel(service: MockDotService(), isDemo: true)
        await model.start()
        // Keep this resize fixture independent of the demo conversation.
        model.snapshot?.messages = (0..<6).map { index in
            Message(id: "wrap-\(index)", senderID: index.isMultiple(of: 2) ? "demo-dot" : "demo-user",
                    role: index.isMultiple(of: 2) ? .assistant : .user,
                    text: "This short exchange fits in the wide window. When the window narrows, each message needs a few more lines.")
        }
        let host = NSHostingController(rootView: ConversationWindow(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 840),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        host.sizingOptions = []
        window.contentViewController = host
        window.setFrame(NSRect(x: 0, y: 0, width: 700, height: 840), display: true)
        try await Task.sleep(for: .milliseconds(450))
        #expect(host.view.bounds.width == 700)
        #expect(model.isNearBottom)
        window.setFrame(NSRect(x: 0, y: 0, width: 400, height: 660), display: true)
        try await Task.sleep(for: .milliseconds(450))
        func scrollViews(in view: NSView) -> [NSScrollView] {
            let own = (view as? NSScrollView).map { [$0] } ?? []
            return own + view.subviews.flatMap { scrollViews(in: $0) }
        }
        let scroll = try #require(scrollViews(in: host.view).max { $0.frame.height < $1.frame.height })
        let document = try #require(scroll.documentView)
        #expect(document.bounds.height > scroll.bounds.height)
        let gap = document.bounds.height - scroll.documentVisibleRect.maxY + scroll.contentInsets.bottom
        #expect(abs(gap) < 3)
        #expect(model.isNearBottom)
        await model.disconnect()
    }
}
