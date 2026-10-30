import AppKit
import ExplorerCore

@MainActor
extension ExplorerWindow {
    @objc func batchRenameItems(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let identity = commandIdentity
        let sources = commandSelection.map(\.url)
        guard sources.count > 1, !application.isOperating, application.ejecting.isEmpty else { return }
        let preview = BatchRenamePreview(sources: sources)
        let alert = NSAlert()
        alert.messageText = "Rename \(sources.count) Items"
        alert.informativeText = "Replace text or add a prefix and suffix. File extensions are preserved."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = preview.view
        alert.window.initialFirstResponder = preview.find
        preview.changed = { valid in alert.buttons[0].isEnabled = valid }
        preview.update()
        fileCommandSheet(alert, window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, self.isCurrentCommand(identity) else { return }
            preview.update()
            guard let changes = preview.changes else { return }
            let application = self.application
            application.runOperation {
                let result = try await BatchRename.perform(changes, operations: application.operations,
                    progress: { record in await application.updateOperation(record) })
                if !result.undo.isEmpty { application.undoStack.append(result.undo) }
                application.updateOperation(result.record)
                if result.record.failed > 0 { application.showActivity(nil) }
            }
        }
    }
}

@MainActor
private final class BatchRenamePreview: NSObject, NSTextFieldDelegate {
    let view = NSStackView()
    let find = NSTextField()
    private let replacement = NSTextField()
    private let prefix = NSTextField()
    private let suffix = NSTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let output = NSTextView()
    private let sources: [URL]
    var changes: [BatchRenameChange]?
    var changed: ((Bool) -> Void)?

    init(sources: [URL]) {
        self.sources = sources
        super.init()
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 8
        view.setFrameSize(NSSize(width: 540, height: 360))
        for (title, field) in [("Find", find), ("Replace with", replacement), ("Prefix", prefix), ("Suffix", suffix)] {
            field.delegate = self
            field.setAccessibilityLabel(title)
            let row = NSStackView(views: [NSTextField(labelWithString: title), field])
            row.spacing = 12
            field.widthAnchor.constraint(equalToConstant: 380).isActive = true
            view.addArrangedSubview(row)
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        output.setFrameSize(NSSize(width: 540, height: 180))
        output.isEditable = false
        output.font = .systemFont(ofSize: NSFont.systemFontSize)
        output.setAccessibilityLabel("Rename preview: original and new names")
        output.isVerticallyResizable = true
        output.textContainer?.widthTracksTextView = true
        scroll.documentView = output
        scroll.widthAnchor.constraint(equalToConstant: 540).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 180).isActive = true
        view.addArrangedSubview(NSTextField(labelWithString: "Preview"))
        view.addArrangedSubview(scroll)
        status.widthAnchor.constraint(equalToConstant: 540).isActive = true
        view.addArrangedSubview(status)
    }

    func controlTextDidChange(_ notification: Notification) { update() }
    func update() {
        do {
            let proposed = try BatchRename.preview(sources, find: find.stringValue, replacement: replacement.stringValue, prefix: prefix.stringValue, suffix: suffix.stringValue)
            changes = proposed
            output.string = proposed.map { "\($0.source.lastPathComponent) → \($0.name)" }.joined(separator: "\n")
            let count = proposed.filter { $0.source.lastPathComponent != $0.name }.count
            status.stringValue = "\(count) items will be renamed."
            status.textColor = .secondaryLabelColor
            changed?(count > 0)
        } catch {
            changes = nil
            output.string = ""
            status.stringValue = error.localizedDescription
            status.textColor = .systemRed
            changed?(false)
        }
    }
}
