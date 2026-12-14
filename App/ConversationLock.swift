import AppKit
import LocalAuthentication
import SwiftUI

/// A privacy gate for windows and commands. The on-disk conversation cache is unchanged.
@MainActor @Observable
final class ConversationLock {
    private static let key = "requireConversationUnlock"
    private let defaults: UserDefaults
    private let authenticate: @MainActor (String) async throws -> Bool
    private(set) var enabled: Bool
    private(set) var locked: Bool
    private(set) var checking = false
    private(set) var error: String?
    private(set) var revision = 0

    init(defaults: UserDefaults, demo: Bool = false,
         authenticate: @escaping @MainActor (String) async throws -> Bool = { reason in
             try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
         }) {
        self.defaults = defaults
        self.authenticate = authenticate
        let protected = !demo && defaults.bool(forKey: Self.key)
        enabled = protected
        locked = protected
    }

    func lock() {
        guard enabled else { return }
        revision += 1
        locked = true
        error = nil
    }

    func unlock() async {
        guard locked else { return }
        await authorize("Unlock your dotChat conversation.") { self.locked = false }
    }

    func setEnabled(_ value: Bool) async {
        guard value != enabled, !locked else { return }
        await authorize(value ? "Turn on conversation lock." : "Turn off conversation lock.") {
            self.defaults.set(value, forKey: Self.key)
            self.enabled = value
        }
    }

    private func authorize(_ reason: String, onSuccess: () -> Void) async {
        guard !checking else { return }
        checking = true
        error = nil
        defer { checking = false }
        let request = revision
        do {
            let accepted = try await authenticate(reason)
            guard request == revision else { return }
            if accepted { onSuccess() }
            else { error = "Authentication failed. Try again." }
        } catch {
            if request == revision { self.error = error.localizedDescription }
        }
    }
}

struct LockedConversation: View {
    let access: ConversationLock

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 32)).foregroundStyle(.secondary)
            Text("dotChat is locked").font(.title2.bold())
            Button("Unlock", systemImage: "touchid") { Task { await access.unlock() } }
                .keyboardShortcut(.defaultAction).disabled(access.checking)
            if let error = access.error {
                Text(error).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("conversationLock")
    }
}
