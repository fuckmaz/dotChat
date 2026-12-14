import AppKit
import SwiftUI

/// The composer is an NSTextView. Transfer the actual window first responder
/// when Find mounts, including when it mounts after the shortcut was handled.
struct ConversationFindField: NSViewRepresentable {
    let model: ChatViewModel
    let request: UUID
    let query: String

    final class Field: NSTextField, NSTextFieldDelegate {
        weak var model: ChatViewModel?
        var lastRequest: UUID?
        override var acceptsFirstResponder: Bool {
            model?.showingSearch == true && super.acceptsFirstResponder
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                model?.searchField = self
                if model?.showingSearch == true { focus() }
            } else if model?.searchField === self {
                model?.searchField = nil
            }
        }

        func focus() {
            guard let window, model?.showingSearch == true else { return }
            guard currentEditor() == nil else { return }
            if window.makeFirstResponder(self) { currentEditor()?.selectAll(nil) }
        }

        func controlTextDidChange(_ obj: Notification) {
            model?.searchText = stringValue
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                model?.closeSearch()
            case #selector(NSResponder.insertNewline(_:)):
                model?.moveSearchResult(forward: !NSEvent.modifierFlags.contains(.shift))
            default: return false
            }
            return true
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.model = model
        field.delegate = field
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.placeholderString = "Find in downloaded messages"
        field.setAccessibilityLabel("Find in downloaded messages")
        field.setAccessibilityIdentifier("conversationSearch")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if field.stringValue != query, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = query
        }

        guard field.lastRequest != request else { return }
        field.lastRequest = request
        DispatchQueue.main.async { [weak field] in
            guard field?.lastRequest == request else { return }
            field?.focus()
        }
    }
}
