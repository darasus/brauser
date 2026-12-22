import AppKit
import SwiftUI

/// The text field in the bar. An AppKit one, because it fills in the rest of an address behind
/// the cursor and hands the arrow keys to the list, which SwiftUI's field can't.
struct AddressField: NSViewRepresentable {
    let bar: BarModel

    func makeCoordinator() -> Coordinator { Coordinator(bar: bar) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 15, weight: .medium)
        field.textColor = .labelColor
        field.placeholderString = "Search or enter an address"
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.isAutomaticTextCompletionEnabled = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Address")
        field.bar = bar
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        let coordinator = context.coordinator
        if coordinator.opened != bar.opened {
            coordinator.opened = bar.opened
            field.stringValue = bar.display
            field.takeFocus()
        } else if field.stringValue != bar.display, !coordinator.isComposing(field) {
            field.stringValue = bar.display
            let typed = bar.completion == bar.display ? bar.typed.utf16.count : bar.display.utf16.count
            field.currentEditor()?.selectedRange = NSRange(location: typed, length: bar.display.utf16.count - typed)
        }
    }

    final class Field: NSTextField {
        var bar: BarModel?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { takeFocus() }
        }

        /// Puts the cursor here with everything selected, so typing replaces the old address.
        func takeFocus() {
            guard let window else { return }
            if currentEditor() == nil { window.makeFirstResponder(self) }
            currentEditor()?.selectAll(nil)
        }

        /// ⌘ Return opens in a new tab. It never reaches the delegate as a command.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if currentEditor() != nil, event.keyCode == 36, event.modifierFlags.contains(.command) {
                bar?.submit(inNewTab: true)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let bar: BarModel
        var opened = -1
        /// The key being handled takes text away.
        private var isDeleting = false
        init(bar: BarModel) { self.bar = bar }

        /// Japanese, Chinese and accents: letters still being put together must be left alone.
        func isComposing(_ field: NSTextField) -> Bool {
            (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField, let editor = field.currentEditor() else { return }
            let text = field.stringValue
            let before = bar.typed
            let atEnd = editor.selectedRange.location == text.utf16.count
            // Shorter than before, or the same because only the filled-in part went: a deletion.
            let deleting = isDeleting || (text.count <= before.count && before.hasPrefix(text))
            bar.type(text, deleting: deleting || !atEnd || isComposing(field))
            guard let completion = bar.completion, !isComposing(field) else { return }
            field.stringValue = completion
            let typed = text.utf16.count
            editor.selectedRange = NSRange(location: typed, length: completion.utf16.count - typed)
        }

        /// Takes the filled-in part as if it was typed, with the cursor behind it.
        private func acceptCompletion(in textView: NSTextView) -> Bool {
            guard let completion = bar.completion, textView.string == completion, textView.selectedRange.length > 0 else { return false }
            bar.type(completion)
            textView.selectedRange = NSRange(location: textView.string.utf16.count, length: 0)
            return true
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if NSStringFromSelector(command).hasPrefix("delete") {
                isDeleting = true
                // The change itself comes right away; if nothing was left to delete, none does.
                DispatchQueue.main.async { self.isDeleting = false }
                return false
            }
            switch command {
            case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveToEndOfLine(_:)),
                 #selector(NSResponder.moveToRightEndOfLine(_:)), #selector(NSResponder.moveToEndOfParagraph(_:)):
                return acceptCompletion(in: textView)
            case #selector(NSResponder.moveDown(_:)): bar.move(by: 1)
            case #selector(NSResponder.moveUp(_:)): bar.move(by: -1)
            case #selector(NSResponder.insertNewline(_:)): bar.submit()
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): bar.submit(inNewTab: true)
            case #selector(NSResponder.cancelOperation(_:)): bar.app?.cancel()
            case #selector(NSResponder.insertTab(_:)):
                // Takes what is filled in, like the right arrow.
                if !acceptCompletion(in: textView) { bar.move(by: 1) }
            case #selector(NSResponder.insertBacktab(_:)): bar.move(by: -1)
            default: return false
            }
            return true
        }
    }
}
