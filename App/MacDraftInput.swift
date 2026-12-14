import AppKit
import DotChatCore
import ImageIO

extension ChatViewModel {
    var hasDraftOverlay: Bool {
        showingPrompts || presentedThread != nil || libraryTab != nil || previewURL != nil
    }

    func canAcceptInput(for key: ConversationKey) -> Bool {
        !hasDraftOverlay && !access.locked && !isConnecting && status == .connected && session?.conversationKey == key
    }

    var screenshotTarget: MacDraftInput.Target? {
        guard let key = session?.conversationKey, canAcceptInput(for: key) else { return nil }
        return .init(key: key, generation: generation, lockRevision: access.revision)
    }
}

@MainActor @Observable
final class MacDraftInput {
    static let editorPreference = "editScreenshotsBeforeAttaching"

    // A lock followed by an unlock must invalidate a capture even if SwiftUI
    // coalesces both transitions and the conversation is still connected.
    struct Target: Equatable {
        let key: ConversationKey
        let generation: UUID
        let lockRevision: Int
    }

    struct Screenshot: Identifiable {
        let id = UUID()
        let image: CGImage
        let target: Target
    }

    var editing: Screenshot?
    private(set) var capturing = false
    private var focusAfterEditing: Target?
    private var selection: (key: ConversationKey, text: String)?
    private var expiry: Task<Void, Never>?

    // A cold Services launch can precede both the SwiftUI scene and account restoration.
    // Hold the text only in memory and bind it to a known conversation before waiting.
    func queue(_ text: String, for key: ConversationKey) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let existing = selection?.key == key ? selection?.text ?? "" : ""
        selection = (key, existing.isEmpty ? text : existing + "\n\n" + text)
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            self?.selection = nil
        }
        return true
    }

    func route(to model: ChatViewModel) {
        if let editing, editing.target != model.screenshotTarget {
            self.editing = nil
        }
        guard let selection else { return }
        if let key = model.session?.conversationKey, key != selection.key {
            self.selection = nil
            expiry?.cancel()
            model.notice = "The conversation changed. Select the text again to use Ask Dot."
            return
        }
        guard editing == nil, model.canAcceptInput(for: selection.key) else { return }
        self.selection = nil
        expiry?.cancel()
        model.draft += (model.draft.isEmpty ? "" : "\n\n") + selection.text
        model.draftChanged()
        model.focusComposer()
    }

    func capture(in model: ChatViewModel, reveal: @escaping () -> Void) {
        guard !model.isDemo, !capturing, editing == nil else { return }
        guard let target = model.screenshotTarget else {
            reveal()
            model.notice = model.hasDraftOverlay
                ? "Close the open panel, then try Screenshot to Dot again."
                : "Unlock and connect dotChat, then try Screenshot to Dot again."
            return
        }
        guard model.draftAttachments.count < 10 else {
            reveal()
            model.notice = "You can attach up to 10 files per message."
            return
        }
        let edit = UserDefaults.standard.bool(forKey: Self.editorPreference)
        capturing = true
        Task {
            defer { capturing = false }
            do {
                // screencapture interprets a held Control key as a clipboard request.
                for _ in 0..<100 where NSEvent.modifierFlags.contains(.control) {
                    try await Task.sleep(for: .milliseconds(25))
                }
                guard !NSEvent.modifierFlags.contains(.control), model.screenshotTarget == target,
                      let image = try await Self.captureRegion(), model.screenshotTarget == target else { return }
                reveal()
                guard model.screenshotTarget == target else { return }
                let shot = Screenshot(image: image, target: target)
                if edit {
                    editing = shot
                } else if let png = ScreenshotEdit.export(image) {
                    attach(png, screenshot: shot, to: model)
                } else {
                    model.notice = "Couldn’t encode the screenshot."
                }
            } catch {
                guard model.screenshotTarget == target else { return }
                reveal()
                model.notice = "Couldn’t capture the selection. Check Screen Recording access in System Settings."
            }
        }
    }

    func attach(_ png: Data, screenshot: Screenshot, to model: ChatViewModel) {
        guard model.screenshotTarget == screenshot.target else { return }
        guard editing == nil || editing?.id == screenshot.id else { return }
        model.addPastedImage(png, isScreenshot: true)
        if editing != nil { focusAfterEditing = screenshot.target }
        else { model.focusComposer() }
    }

    func editorDismissed(in model: ChatViewModel) {
        if let focusAfterEditing, model.screenshotTarget == focusAfterEditing {
            model.focusComposer()
        }
        focusAfterEditing = nil
        route(to: model)
    }

    @concurrent private static func captureRegion() async throws -> CGImage? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Screenshot.png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-i", "-s", "-x", "-d", "-t", "png", file.path]
        let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        // Escape cancels the system picker without producing a file.
        guard result == 0, FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try Data(contentsOf: file)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}
