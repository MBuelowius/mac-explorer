import AppKit

@MainActor
enum HomeLocations {
    static var standard: [(String, URL)] {
        let manager = FileManager.default
        let folders: [(String, FileManager.SearchPathDirectory)] = [
            ("Applications", .applicationDirectory), ("Desktop", .desktopDirectory),
            ("Documents", .documentDirectory), ("Downloads", .downloadsDirectory),
            ("Pictures", .picturesDirectory), ("Music", .musicDirectory), ("Movies", .moviesDirectory)
        ]
        return folders.compactMap { title, directory in
            guard let url = manager.urls(for: directory, in: directory == .applicationDirectory ? .localDomainMask : .userDomainMask).first,
                  manager.fileExists(atPath: url.path) else { return nil }
            return (title, url)
        }
    }

    static func connect(from window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "Connect to Server"
        alert.informativeText = "Enter a server address, such as smb://server/share. macOS handles sign-in and mounts the volume."
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        let address = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        address.placeholderString = "smb://server/share"
        address.setAccessibilityLabel("Server address")
        alert.accessoryView = address
        alert.window.initialFirstResponder = address
        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let text = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                  ["smb", "afp", "nfs", "http", "https"].contains(scheme),
                  let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
                let error = NSAlert()
                error.messageText = "Invalid Server Address"
                error.informativeText = "Use smb://, afp://, nfs://, http:// or https:// followed by a server name. Enter credentials in the macOS sign-in dialog."
                if let window { error.beginSheetModal(for: window) } else { error.runModal() }
                return
            }
            // Finder owns network authentication and volume mounting, including WebDAV.
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error { Task { @MainActor in
                    let failure = NSAlert(error: error)
                    if let window { failure.beginSheetModal(for: window) } else { failure.runModal() }
                } }
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: complete) }
        else { complete(alert.runModal()) }
    }
}

@MainActor
final class RecentFilesTable: NSTableView {
    var openSelection: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 || (event.keyCode == 125 && event.modifierFlags.contains(.command)) {
            openSelection?()
        } else if event.keyCode == 49, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            NSApp.sendAction(#selector(ExplorerWindow.quickLook(_:)), to: nil, from: self)
        } else { super.keyDown(with: event) }
    }
}
