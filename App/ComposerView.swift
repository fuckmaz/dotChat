import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DotChatCore

struct ComposerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chatBodyFontSize) private var fontSize
    @AppStorage("sendWithCommandReturn") private var sendWithCommandReturn = false
    @Bindable var model: ChatViewModel
    @State private var editorHeight: CGFloat = 26
    @State private var dropTargeted = false

    @State private var promptIndex = 0
    @State private var dismissedPrompt: String?

    private var suggestions: [SavedPrompt] {
        guard !model.showingSearch, dismissedPrompt != model.draft else { return [] }
        return model.prompts.matches(model.draft)
    }

    private func insert(_ prompt: SavedPrompt) {
        guard model.prompts.matches(model.draft).contains(prompt) else { return }
        model.draft = prompt.body
        dismissedPrompt = prompt.body
        model.draftChanged()
        model.focusRequest = UUID()
    }

    private func handlePromptKey(_ key: UInt16) -> Bool {
        let items = suggestions
        guard !items.isEmpty else { return false }
        switch key {
        case 53: dismissedPrompt = model.draft
        case 125, 126:
            promptIndex = (promptIndex + (key == 125 ? 1 : items.count - 1)) % items.count
        case 36, 76, 48: insert(items[min(promptIndex, items.count - 1)])
        default: return false
        }
        return true
    }

    var body: some View {
        VStack(spacing: 6) {
            if let target = model.replyTarget {
                HStack(spacing: 6) {
                    ReplyLink(target: target, model: model, composing: true)
                    Spacer(minLength: 0)
                    Button(action: model.cancelReply) {
                        Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Cancel reply").help("Cancel reply and keep draft")
                }.padding(.horizontal, 8)
            }
            if !suggestions.isEmpty {
                promptMenu
            }
            controls
        }
        .onChange(of: model.draft) { _, value in
            promptIndex = 0
            if value != dismissedPrompt { dismissedPrompt = nil }
        }
    }

    private var promptMenu: some View {
        let items = suggestions
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items.enumerated(), id: \.element.id) { index, item in
                        Button { insert(item) } label: {
                            HStack {
                                Text("/" + item.name).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                                Text(item.body).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                                if promptIndex == index { Image(systemName: "return") }
                            }
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(promptIndex == index ? Color.accentColor.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).id(item.id)
                    }
                }
            }
            .frame(height: CGFloat(min(3, items.count) * 30))
            .onChange(of: promptIndex) { _, index in
                if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
            }
        }.padding(5).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(alignment: .bottom, spacing: 10) {
                Button { model.chooseAttachments() } label: {
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium))
                        .frame(width: 20, height: 20)
                }
                .chatGlassButton().buttonBorderShape(.circle).controlSize(.large)
                .frame(width: 44, height: 44)
                .disabled(model.session == nil || model.draftAttachments.count >= AttachmentPolicy.maxCount)
                .help("Attach an image or document").accessibilityLabel("Add attachment")

                editor

                Button {
                    if !handlePromptKey(36) { model.send() }
                } label: {
                    Image(systemName: suggestions.isEmpty ? "arrow.up" : "return").font(.system(size: 15, weight: .semibold))
                        .frame(width: 20, height: 20)
                }
                .chatGlassButton(prominent: true).buttonBorderShape(.circle).controlSize(.large)
                .tint(.accentColor).frame(width: 44, height: 44)
                .disabled(suggestions.isEmpty && !model.canSend)
                .help(suggestions.isEmpty ? (sendWithCommandReturn ? "Send message (Command–Return)" : "Send message (Return)") : "Insert prompt")
                .accessibilityLabel(suggestions.isEmpty ? "Send message" : "Insert prompt")
                .accessibilityIdentifier("sendMessage")
            }
        }
        .onDrop(of: [.fileURL, .png], isTargeted: $dropTargeted) { providers in
            acceptDrops(providers)
        }
    }

    func acceptDrops(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            let isFile = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            guard isFile || provider.hasItemConformingToTypeIdentifier(UTType.png.identifier),
                  let input = model.beginAttachmentInput() else { continue }
            accepted = true
            if isFile {
                _ = provider.loadObject(ofClass: URL.self) { [weak model] url, _ in
                    Task { @MainActor in await model?.finishAttachmentInput(input, files: url.map { [$0] } ?? []) }
                }
            } else {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { [weak model] data, _ in
                    Task { @MainActor in await model?.finishAttachmentInput(input, png: data) }
                }
            }
        }
        return accepted
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !model.draftAttachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(model.draftAttachments) { attachment in
                            let code = AttachmentPolicy.isDeveloperFile(attachment.name)
                            HStack(alignment: code ? .top : .center, spacing: 7) {
                                Button { model.previewDraft(attachment.id) } label: {
                                    if code {
                                        DraftCodePreview(file: attachment)
                                    } else {
                                        HStack(spacing: 6) {
                                            Image(systemName: "eye").foregroundStyle(.secondary)
                                            Text(attachment.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 156)
                                        }.contentShape(Rectangle())
                                    }
                                }
                                .buttonStyle(.plain).help("Quick Look " + attachment.name)
                                .accessibilityLabel("Preview " + attachment.name)
                                Button { model.removeAttachment(attachment.id) } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                        .frame(width: 16, height: code ? 31 : 16)
                                }.buttonStyle(.plain).help("Remove \(attachment.name)")
                                    .accessibilityLabel("Remove \(attachment.name)")
                            }
                            .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                            .font(.caption).padding(.horizontal, code ? 0 : 10).padding(.vertical, code ? 0 : 8)
                            .background(.primary.opacity(code ? 0 : 0.05), in: RoundedRectangle(cornerRadius: 8))
                            .containerRelativeFrame(code ? .horizontal : []) { width, _ in min(width, 420) }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            NativeComposer(text: $model.draft, measuredHeight: $editorHeight,
                           fontSize: fontSize, autofocus: !model.showingSearch, focusRequest: model.focusRequest, sendWithCommandReturn: sendWithCommandReturn,
                           placeholder: model.session.map { "Message \($0.dot.displayName)" } ?? "Message your Dot",
                           onPromptKey: handlePromptKey,
                           onSend: {
                               if model.showingSearch { model.openSearch() }
                               else if !handlePromptKey(36) { model.send() }
                           }, onChange: { model.draftChanged() },
                           onFiles: { urls in
                               guard let input = model.beginAttachmentInput() else { return }
                               Task { await model.finishAttachmentInput(input, files: urls) }
                           },
                           onImage: { model.addPastedImage($0) })
                // A different account or room must never inherit an active
                // input-method composition, even when both drafts are empty.
                .id(model.session?.conversationKey)
                .frame(height: min(max(editorHeight, 26), 152))
                .accessibilityIdentifier("messageComposer")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .chatGlassSurface()
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .stroke(dropTargeted ? Color.accentColor : .clear, lineWidth: 2))
    }
}

private struct NativeComposer: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let fontSize: CGFloat
    let autofocus: Bool
    let focusRequest: UUID
    let sendWithCommandReturn: Bool
    let placeholder: String
    let onPromptKey: (UInt16) -> Bool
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
        editor.font = .systemFont(ofSize: fontSize)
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
        editor.sendWithCommandReturn = sendWithCommandReturn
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
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        }
        context.coordinator.lastModelText = text
        if !editor.hasMarkedText(), editor.font?.pointSize != fontSize {
            editor.font = .systemFont(ofSize: fontSize)
        }
        editor.sendWithCommandReturn = sendWithCommandReturn
        editor.placeholder = placeholder
        editor.onPromptKey = onPromptKey
        editor.onSend = onSend; editor.onFiles = onFiles; editor.onImage = onImage
        editor.needsDisplay = true
        context.coordinator.measure(editor)
        if context.coordinator.lastFocus != focusRequest {
            context.coordinator.lastFocus = focusRequest
            if autofocus {
                let coordinator = context.coordinator
                DispatchQueue.main.async {
                    guard coordinator.parent.autofocus else { return }
                    editor.window?.makeFirstResponder(editor)
                }
            }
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
    var onPromptKey: ((UInt16) -> Bool)?
    var onSend: (() -> Void)?
    var onFiles: (([URL]) -> Void)?
    var onImage: ((Data) -> Void)?
    var placeholder = ""
    var sendWithCommandReturn = false
    override func keyDown(with event: NSEvent) {
        let returnKey = event.keyCode == 36 || event.keyCode == 76
        let command = event.modifierFlags.contains(.command)
        if !hasMarkedText(), event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           onPromptKey?(event.keyCode) == true { return }
        if returnKey && !hasMarkedText() {
            if !event.modifierFlags.contains(.shift) && !event.modifierFlags.contains(.option),
               !sendWithCommandReturn || command {
                onSend?()
                return
            }
            if sendWithCommandReturn && !command {
                insertNewline(nil)
                return
            }
        }
        super.keyDown(with: event)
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
