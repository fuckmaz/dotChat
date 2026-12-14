import AppKit
import DotChatCore
import SwiftUI
import UniformTypeIdentifiers

/// The card surface is drawn by SwiftUI. AppKit handles its click and Finder drag.
struct AttachmentDragButton: NSViewRepresentable {
    let attachment: AttachmentReference
    let model: ChatViewModel

    func makeNSView(context: Context) -> DragButton {
        let button = DragButton()
        // This is a hit target over the SwiftUI card. AppKit otherwise
        // draws its default “Button” title over the filename.
        button.title = ""
        button.alternateTitle = ""
        button.isBordered = false
        button.focusRingType = .exterior
        button.target = button
        button.action = #selector(DragButton.preview)
        button.setAccessibilityRole(.button)
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DragButton, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    func updateNSView(_ button: DragButton, context: Context) {
        button.attachment = attachment
        button.model = model
        button.setAccessibilityLabel("Preview " + attachment.name)
        button.setAccessibilityHelp("Drag to a Finder folder or the desktop to save a copy.")
        button.toolTip = "Click to preview or drag to save a copy"
    }

    final class DragButton: NSButton, NSDraggingSource {
        var attachment: AttachmentReference?
        weak var model: ChatViewModel?
        private var mouseStart: NSPoint?

        @objc func preview() {
            guard let attachment, let model else { return }
            Task { await model.preview(attachment) }
        }

        @objc func saveAs() {
            guard let attachment, let model else { return }
            Task { await model.saveAttachment(attachment) }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            for (title, action) in [("Preview", #selector(preview)), ("Save As…", #selector(saveAs))] {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
            return menu
        }

        override func mouseDown(with event: NSEvent) {
            mouseStart = event.locationInWindow
        }

        override func mouseUp(with event: NSEvent) {
            defer { mouseStart = nil }
            guard mouseStart != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            performClick(nil)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseStart, let model, let attachment,
                  let conversation = model.session?.conversationKey else { return }
            let point = event.locationInWindow
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
            mouseStart = nil
            let provider = AttachmentPromise.makeProvider(for: attachment) { [weak model] destination in
                guard let model else { throw CancellationError() }
                try await model.exportDraggedAttachment(attachment, to: destination, conversation: conversation)
            }
            let item = NSDraggingItem(pasteboardWriter: provider)
            let local = convert(point, from: nil)
            let icon = NSWorkspace.shared.icon(for: UTType(provider.fileType) ?? .data)
            item.setDraggingFrame(NSRect(x: local.x - 20, y: local.y - 20, width: 40, height: 40), contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }

        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() {
            NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        }
    }
}

@MainActor
enum AttachmentPromise {
    static func makeProvider(for attachment: AttachmentReference,
                             export: @escaping @MainActor @Sendable (URL) async throws -> Void) -> NSFilePromiseProvider {
        let name = Self.safeName(attachment.name)
        let type = UTType(filenameExtension: (name as NSString).pathExtension)
            ?? attachment.mimeType.flatMap { UTType(mimeType: $0) }
            ?? .data
        let writer = AttachmentPromiseWriter(name: name, export: export)
        let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: writer)
        // The delegate reference is weak. Keep it with the promise after the row scrolls away.
        provider.userInfo = writer
        return provider
    }

    private static func safeName(_ original: String) -> String {
        let scalars = original.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let name = String(String.UnicodeScalarView(scalars))
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard cleaned.utf8.count > 240 else { return cleaned.isEmpty ? "Attachment" : cleaned }
        let ext = (cleaned as NSString).pathExtension
        let suffix = !ext.isEmpty && ext.utf8.count <= 20 ? "." + ext : ""
        let base = suffix.isEmpty ? cleaned : (cleaned as NSString).deletingPathExtension
        let prefix = String(decoding: base.utf8.prefix(232 - suffix.utf8.count), as: UTF8.self)
        return prefix + suffix
    }
}

private final class AttachmentPromiseWriter: NSObject, NSFilePromiseProviderDelegate {
    private let name: String
    private let export: @MainActor @Sendable (URL) async throws -> Void

    init(name: String, export: @escaping @MainActor @Sendable (URL) async throws -> Void) {
        self.name = name
        self.export = export
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { name }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { .main }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping @Sendable (Error?) -> Void) {
        Task { @MainActor [export] in
            do {
                try await export(url)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }
}
