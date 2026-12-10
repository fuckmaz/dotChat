import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DotChatCore

struct ComposerView: View {
    @Bindable var model: ChatViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var editorHeight: CGFloat = 26
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !model.draftAttachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(model.draftAttachments) { attachment in
                            HStack(spacing: 7) {
                                Image(systemName: "doc.fill").foregroundStyle(.secondary)
                                Text(attachment.name).lineLimit(1).frame(maxWidth: 170)
                                Button { model.removeAttachment(attachment.id) } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }.buttonStyle(.plain).help("Remove \(attachment.name)")
                            }
                            .font(.caption).padding(.horizontal, 10).padding(.vertical, 8)
                            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            HStack(alignment: .bottom, spacing: 10) {
                Button { model.chooseAttachments() } label: {
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .disabled(model.session == nil || model.draftAttachments.count >= 10)
                .help("Attach an image or document").accessibilityLabel("Add attachment")

                NativeComposer(text: $model.draft, measuredHeight: $editorHeight,
                               focusRequest: model.focusRequest,
                               placeholder: model.session.map { "Message \($0.dot.displayName)" } ?? "Message your Dot",
                               onSend: { model.send() }, onChange: { model.draftChanged() },
                               onFiles: { urls in Task { await model.addAttachments(urls) } },
                               onImage: { model.addPastedImage($0) })
                    // A different account or room must never inherit an active
                    // input-method composition, even when both drafts are empty.
                    .id(model.session?.conversationKey)
                    .frame(height: min(max(editorHeight, 26), 152))
                    .accessibilityIdentifier("messageComposer")

                Button { model.send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(model.canSend ? Color.white : Color.secondary)
                        .frame(width: 29, height: 29)
                        .background(model.canSend ? Color.accentColor : Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain).disabled(!model.canSend)
                .help("Send message (Return)").accessibilityLabel("Send message")
                .accessibilityIdentifier("sendMessage")
            }
        }
        .padding(12)
        .background(ChatPalette.composer(colorScheme), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(dropTargeted ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: dropTargeted ? 2 : 1))
        .onDrop(of: [.fileURL, .png], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier("public.file-url") {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in await model.addAttachments([url]) }
                    }
                } else if provider.hasItemConformingToTypeIdentifier("public.png") {
                    provider.loadDataRepresentation(forTypeIdentifier: "public.png") { data, _ in
                        guard let data else { return }
                        Task { @MainActor in model.addPastedImage(data) }
                    }
                }
            }
            return !providers.isEmpty
        }
    }
}

private struct NativeComposer: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let focusRequest: UUID
    let placeholder: String
    let onSend: () -> Void
    let onChange: () -> Void
    let onFiles: ([URL]) -> Void
    let onImage: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = ComposerTextView()
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = true
        editor.isContinuousSpellCheckingEnabled = true
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize: 14)
        editor.textColor = .labelColor
        editor.insertionPointColor = .controlAccentColor
        editor.textContainerInset = NSSize(width: 0, height: 4)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.delegate = context.coordinator
        editor.onSend = onSend
        editor.onFiles = onFiles
        editor.onImage = onImage
        editor.placeholder = placeholder
        editor.setAccessibilityLabel("Message")
        editor.setAccessibilityIdentifier("messageComposer")
        scroll.documentView = editor
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? ComposerTextView else { return }
        context.coordinator.parent = self
        // Marked text can be ahead of the binding while an input method is
        // composing. Only an actual model edit may replace it during a refresh.
        if editor.string != text,
           !editor.hasMarkedText() || text != context.coordinator.lastModelText {
            editor.string = text
        }
        context.coordinator.lastModelText = text
        editor.placeholder = placeholder
        editor.onSend = onSend; editor.onFiles = onFiles; editor.onImage = onImage
        editor.needsDisplay = true
        context.coordinator.measure(editor)
        if context.coordinator.lastFocus != focusRequest {
            context.coordinator.lastFocus = focusRequest
            DispatchQueue.main.async { editor.window?.makeFirstResponder(editor) }
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeComposer
        var lastFocus: UUID?
        var lastModelText: String
        init(_ parent: NativeComposer) {
            self.parent = parent
            lastModelText = parent.text
        }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? ComposerTextView else { return }
            parent.text = editor.string
            lastModelText = editor.string
            parent.onChange()
            measure(editor)
            editor.needsDisplay = true
        }
        func measure(_ editor: NSTextView) {
            guard let container = editor.textContainer, let layout = editor.layoutManager else { return }
            layout.ensureLayout(for: container)
            let height = max(26, layout.usedRect(for: container).height + 8)
            if abs(parent.measuredHeight - height) > 1 {
                let binding = parent.$measuredHeight
                DispatchQueue.main.async { binding.wrappedValue = height }
            }
        }
    }
}

@MainActor
final class ComposerTextView: NSTextView {
    var onSend: (() -> Void)?
    var onFiles: (([URL]) -> Void)?
    var onImage: ((Data) -> Void)?
    var placeholder = ""
    override func keyDown(with event: NSEvent) {
        let returnKey = event.keyCode == 36 || event.keyCode == 76
        if returnKey && !event.modifierFlags.contains(.shift) && !event.modifierFlags.contains(.option)
            && !hasMarkedText() {
            onSend?()
        } else { super.keyDown(with: event) }
    }
    override func paste(_ sender: Any?) {
        if !pasteAttachment(from: .general) { super.paste(sender) }
    }

    /// Keep attachment routing independent of the system clipboard so it can be
    /// verified with a private pasteboard. Plain text retains NSTextView's paste.
    @discardableResult
    func pasteAttachment(from board: NSPasteboard) -> Bool {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onFiles?(urls)
        } else if let data = board.data(forType: .png) {
            onImage?(data)
        } else if let tiff = board.data(forType: .tiff), let image = NSBitmapImageRep(data: tiff),
                  let png = image.representation(using: .png, properties: [:]) {
            onImage?(png)
        } else { return false }
        return true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, !hasMarkedText() {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.placeholderTextColor
            ]
            placeholder.draw(at: NSPoint(x: textContainerInset.width, y: textContainerInset.height), withAttributes: attributes)
        }
    }
}
