import AppKit
import DotChatCore
import SwiftUI
import Testing
@testable import dotChat

@MainActor struct SwipeReplyTests {
    @Test func onlyCommitsOnceOnReleaseForBothScrollingPreferences() {
        for natural in [true, false] {
            var swipe = ReplySwipe()
            let step: CGFloat = natural ? 32 : -32
            #expect(swipe.update(phase: .began, dx: step, dy: 1, natural: natural) == false)
            #expect(swipe.update(phase: .changed, dx: step, dy: -2, natural: natural) == false)
            #expect(swipe.update(phase: .ended, dx: 0, dy: 0, natural: natural) == true)
            #expect(swipe.update(phase: .ended, dx: 0, dy: 0, natural: natural) == false)
        }
    }

    @Test func ignoresVerticalScrollReversalShortSwipesMomentumAndCancellation() {
        for (x, y) in [(0, 20), (14, 14), (-70, 0)] {
            var swipe = ReplySwipe()
            _ = swipe.update(phase: .began, dx: CGFloat(x), dy: CGFloat(y))
            _ = swipe.update(phase: .changed, dx: 200, dy: 0)
            #expect(swipe.update(phase: .ended, dx: 0, dy: 0) == false)
        }
        var swipe = ReplySwipe()
        _ = swipe.update(phase: .began, dx: 80, dy: 0)
        _ = swipe.update(phase: .changed, dx: -45, dy: 0)
        #expect(swipe.update(phase: .ended, dx: 0, dy: 0) == false)
        _ = swipe.update(phase: .began, dx: 75, dy: 0)
        #expect(swipe.update(phase: .cancelled, dx: 0, dy: 0) == false)
        _ = swipe.update(phase: .began, dx: 75, dy: 0)
        #expect(swipe.update(phase: .ended, dx: 0, dy: 0, momentum: true) == false)
    }

    @Test func renderedBubblesRouteReplyWithoutSendingAndLeaveTablesScrollable() async throws {
        let model = ChatViewModel(isDemo: true)
        await model.start()
        let answer = Message(id: "answer", senderID: "demo-dot", role: .assistant,
                             text: "Two columns\n\n| One | Two |\n| --- | --- |\n| A | B |")
        let user = Message(id: "user", senderID: "me", role: .user, text: "What do you mean?")
        model.snapshot = ConversationSnapshot(session: MockDotService.session, messages: [answer, user])
        model.draft = "draft"
        let host = NSHostingController(rootView: ChatView(model: model).environment(\.opaqueChatControls, true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: 810),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = host
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        func findRegions(_ view: NSView) -> [ReplySwipeSurface.Region] {
            if let region = view as? ReplySwipeSurface.Region { return [region] }
            return view.subviews.flatMap { findRegions($0) }
        }
        let regions = findRegions(host.view)
        func swipe(_ id: String?, overTop: Bool = false) throws {
            let region = try #require(regions.first { $0.surface?.messageID == id })
            let rect = region.convert(region.bounds.intersection(region.visibleRect), to: nil)
            try #require(rect.width > 10 && rect.height > 10)
            let point = CGPoint(x: rect.midX, y: overTop ? rect.maxY - 10 : rect.midY)
            for phase: NSEvent.Phase in [.began, .changed, .ended] {
                ReplySwipeSurface.Router.shared.route(in: window, at: point, phase: phase,
                    dx: phase == .changed ? 75 : 0, dy: 0, natural: true, momentum: false)
            }
        }
        try swipe(nil)
        #expect(model.replyTarget == nil)
        try swipe("answer", overTop: true)
        #expect(model.replyTarget?.parentID == "answer")
        try swipe("user")
        #expect(model.replyTarget?.parentID == "user")
        #expect(model.draft == "draft")
        #expect(model.snapshot?.pendingSends.isEmpty == true)
        #expect(model.messages.count == 2)
    }
}
