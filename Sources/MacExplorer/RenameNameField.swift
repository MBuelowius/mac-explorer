import AppKit

@MainActor
final class RenameNameField: NSTextField {
    var initialSelection: NSRange?

    override class var cellClass: AnyClass? {
        get { RenameNameCell.self }
        set { super.cellClass = newValue }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, let editor = currentEditor() as? NSTextView {
            applyInitialSelection(to: editor)
        }
        return accepted
    }

    fileprivate func applyInitialSelection(to editor: NSTextView) {
        guard let initialSelection, let window,
              window.sheetParent?.attachedSheet === window,
              window.firstResponder === editor, currentEditor() === editor,
              editor.window === window, editor.isFieldEditor else { return }
        editor.setSelectedRange(initialSelection)
        self.initialSelection = nil
    }
}

@MainActor
private final class RenameNameCell: NSTextFieldCell {
    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText,
                         delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: rect, in: controlView, editor: textObj,
                     delegate: delegate, start: selStart, length: selLength)
        // Cell selection can finish after responder admission; apply only to the admitted editor.
        if let field = controlView as? RenameNameField, let editor = textObj as? NSTextView {
            field.applyInitialSelection(to: editor)
        }
    }
}
