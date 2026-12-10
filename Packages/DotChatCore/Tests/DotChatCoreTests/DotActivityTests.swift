import Foundation
import Testing
@testable import DotChatCore

@Suite("Dot activity leases")
struct DotActivityTests {
    let now = Date(timeIntervalSince1970: 1_000)

    @Test func inlineProgressShowsEvenWhenTypingIsFalseAndExpires() {
        var state = DotActivityTracker()
        let accepted = state.receive(beat(revision: 1, text: " Searching\n the web ", typing: false), dotMemberID: "dot", now: now)
        #expect(accepted)
        #expect(state.activity(now: now)?.text == "Searching the web")
        #expect(state.activity(now: now)?.emoji == "🔎")
        #expect(state.nextExpiry == now.addingTimeInterval(6))
        #expect(state.activity(now: now.addingTimeInterval(6)) == nil)
        state.expire(now: now.addingTimeInterval(6))
        #expect(state.nextExpiry == nil)
    }

    @Test func legacyTypingAndToolLeasesStopAndExpireIndependently() {
        var state = DotActivityTracker()
        state.receive(beat(), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now)?.kind == .typing)
        #expect(state.nextExpiry == now.addingTimeInterval(8))
        state.receive(beat(tool: true), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now)?.kind == .tools)
        #expect(state.activity(now: now.addingTimeInterval(9)) != nil)
        #expect(state.nextExpiry == now.addingTimeInterval(30))
        state.receive(beat(typing: false), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now) == nil)
    }

    @Test func staleRevisionsAndLegacyMirrorsCannotReviveStoppedProgress() {
        var state = DotActivityTracker()
        state.receive(beat(revision: 2, text: "Working"), dotMemberID: "dot", now: now)
        let duplicate = state.receive(beat(revision: 2, text: "Duplicate"), dotMemberID: "dot", now: now.addingTimeInterval(2))
        #expect(!duplicate)
        #expect(state.nextExpiry == now.addingTimeInterval(6))
        state.receive(beat(revision: 3, typing: false), dotMemberID: "dot", now: now)
        let stale = state.receive(beat(revision: 1, text: "Old"), dotMemberID: "dot", now: now)
        let mirror = state.receive(beat(), dotMemberID: "dot", now: now)
        #expect(!stale)
        #expect(!mirror)
        #expect(state.activity(now: now) == nil)
    }

    @Test func replyDismissalRejectsOldLabelsAndAcceptsExplicitContinuations() {
        var state = DotActivityTracker()
        state.observe(message("user-1", role: .user, seconds: 0))
        state.receive(beat(revision: 1, text: "Thinking"), dotMemberID: "dot", now: now)
        state.observe(message("reply-1", role: .assistant, seconds: 1), hideIndicator: true)
        #expect(state.activity(now: now) == nil)
        let late = state.receive(beat(revision: 2, text: "Late label"), dotMemberID: "dot", now: now)
        #expect(!late)
        state.receive(beat(revision: 3, text: "Continuing", afterReply: "reply-2"), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now) == nil)
        state.observe(message("reply-2", role: .assistant, seconds: 2), hideIndicator: true)
        #expect(state.activity(now: now)?.text == "Continuing")
        state.observe(message("reply-3", role: .assistant, seconds: 3), hideIndicator: true)
        #expect(state.activity(now: now) == nil)
    }

    @Test func progressWaitsForItsUserMessageAndRejectsOtherMembers() {
        var state = DotActivityTracker()
        state.observe(message("old-user", role: .user, seconds: -1))
        state.receive(beat(revision: 1, text: "New request"), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now) == nil)
        state.observe(message("user-1", role: .user, seconds: 0))
        #expect(state.activity(now: now)?.text == "New request")
        let other = state.receive(beat(revision: 2, text: "Wrong account", member: "other"), dotMemberID: "dot", now: now)
        #expect(!other)
        #expect(state.activity(now: now)?.text == "New request")
        state.observe(message("user-2", role: .user, seconds: 1))
        #expect(state.activity(now: now) == nil)
    }

    @Test func imageOnlyInlineProgressStillShowsAnIndicator() {
        var state = DotActivityTracker()
        state.receive(beat(revision: 1, text: "  ", typing: false), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now) != nil)
        #expect(state.activity(now: now)?.label(dotName: "Orbit") == "Orbit is working…")
    }

    @Test func recoveredHistoryAdvancesLiveRequestsButInitialHistoryDoesNotSuppressProgress() {
        var state = DotActivityTracker()
        state.recoverUser(message("old-user", role: .user, seconds: -100))
        state.receive(beat(revision: 1, text: "Proactive work"), dotMemberID: "dot", now: now)
        #expect(state.activity(now: now)?.text == "Proactive work")
        state.observe(message("old-user", role: .user, seconds: -1))
        #expect(state.activity(now: now) == nil)
        state.recoverUser(message("user-1", role: .user, seconds: 0))
        #expect(state.activity(now: now)?.text == "Proactive work")
    }

    private func beat(revision: Int? = nil, text: String? = nil, typing: Bool = true,
                      tool: Bool = false, afterReply: String? = nil, member: String = "dot") -> WireJSON {
        var payload: [String: WireJSON] = ["source": .object(["role": .string("user"), "account_user_id": .string(member)]),
            "typing": .bool(typing), "tool_typing": .bool(tool)]
        if let revision {
            var progress: [String: WireJSON] = ["request_id": .string("user-1"), "revision": .number(Double(revision))]
            if let text { progress["inline"] = .object(["text": .string(text), "emoji": .string("🔎")]) }
            if let afterReply { progress["after_reply_message_id"] = .string(afterReply) }
            payload["progress"] = .object(progress)
        }
        return .object(payload)
    }
    private func message(_ id: String, role: MessageRole, seconds: TimeInterval) -> Message {
        Message(id: id, senderID: role == .user ? "viewer" : "dot", role: role, text: "Fixture", createdAt: now.addingTimeInterval(seconds))
    }
}
