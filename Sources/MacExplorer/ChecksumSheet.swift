import AppKit
import ExplorerCore

@MainActor
extension ExplorerWindow {
    @objc func calculateChecksum(_ sender: Any?) {
        guard commandBrowser.selected.count == 1, let entry = commandBrowser.selected.first, !entry.isDirectory, let window else { return }
        let alert = NSAlert()
        alert.messageText = "SHA-256 Checksum"
        alert.informativeText = "Calculating the checksum of \(entry.name)…"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Copy Checksum").isEnabled = false
        let field = NSTextField(wrappingLabelWithString: "")
        field.isSelectable = true
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.frame = NSRect(x: 0, y: 0, width: 420, height: 54)
        field.setAccessibilityLabel("SHA-256 checksum")
        alert.accessoryView = field
        let work = Task.detached(priority: .userInitiated) { try FileChecksum.sha256(entry.url) }
        let presentation = Task { @MainActor in
            do {
                let digest = try await work.value
                guard !Task.isCancelled else { return }
                field.stringValue = digest
                alert.informativeText = entry.name
                alert.buttons[0].title = "Done"
                alert.buttons[1].isEnabled = true
            } catch {
                guard !Task.isCancelled else { return }
                alert.informativeText = error.localizedDescription
                alert.buttons[0].title = "Close"
            }
        }
        alert.beginSheetModal(for: window) { response in
            presentation.cancel(); work.cancel()
            if response == .alertSecondButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(field.stringValue, forType: .string)
            }
        }
    }
}
