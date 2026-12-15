// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class CreateShortcutDialogViewModel {
    // User's working directory
    let workingDirectory: String
    // Placeholder text of destination path textbox
    let destinationPlaceholder = NSHomeDirectory() + "/"
    // Tells whether destination path exists
    private(set) var destinationPathExists = false
    // Tells whether the shortcut has been created
    private(set) var shortcutCreatedSuccessfully = false
    // Shortcut name with extension
    private(set) var shortcutCompleteName = ""
    // Full path of the destination item
    private(set) var fullPath: String?
    // macOS: a symbolic link in place of the default Finder alias.
    var createsSymbolicLink = false

    var shortcutName: String?

    // Destination of the shortcut chosen by the user (a path or a URL).
    // macOS: upstream also takes a command with arguments and looks names up in PATH; an alias has no arguments, so
    // only an existing path (~ expanded) or a URL with a scheme is accepted.
    var shortcutTarget = "" {
        didSet {
            let trimmed = shortcutTarget.trimmingCharacters(in: .whitespaces)
            let path = (trimmed as NSString).expandingTildeInPath
            if trimmed.isEmpty {
                (destinationPathExists, isLocationValid, fullPath) = (false, false, nil)
            } else if path.hasPrefix("/"), path != "/", FileManager.default.fileExists(atPath: path) {
                (destinationPathExists, isLocationValid, fullPath) = (true, true, (path as NSString).standardizingPath)
            } else {
                let url = URL(string: trimmed)
                (destinationPathExists, isLocationValid, fullPath) = (false, url?.scheme != nil && url?.host() != nil, trimmed)
            }
            autoFillName()
        }
    }

    // Tells if the selected destination is valid (Path exists or URL is well-formed). Used to enable primary button
    private(set) var isLocationValid = false

    var showWarningTip: Bool { !shortcutTarget.isEmpty && !isLocationValid }

    var showNameWarningTip: Bool { !shortcutTarget.isEmpty && !FilesystemHelpers.isValidForFilename(shortcutName ?? "") }

    var isShortcutValid: Bool { isLocationValid && !showNameWarningTip && !shortcutTarget.isEmpty }

    init(_ workingDirectory: String) {
        self.workingDirectory = workingDirectory
    }

    // macOS: SHBrowseForFolder -> NSOpenPanel, which also picks files.
    func selectDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        shortcutTarget = url.path
    }

    func createShortcutAsync() async {
        // macOS: .lnk and .url -> an alias or symbolic link without an extension, and .webloc.
        let fileExtension = destinationPathExists ? "" : ".webloc"
        let shortcutName = shortcutName ?? ""
        shortcutCompleteName = shortcutName + fileExtension
        var filePath = (workingDirectory as NSString).appendingPathComponent(shortcutCompleteName)
        var fileNumber = 1
        while FilesystemOperations.exists(filePath) {
            fileNumber += 1
            shortcutCompleteName = "\(shortcutName) (\(fileNumber))\(fileExtension)"
            filePath = (workingDirectory as NSString).appendingPathComponent(shortcutCompleteName)
        }
        shortcutCreatedSuccessfully = FilesystemOperations.createOrUpdateLink(filePath, fullPath ?? "", symbolic: createsSymbolicLink)
    }

    private func autoFillName() {
        if destinationPathExists, let fullPath {
            shortcutName = (fullPath as NSString).lastPathComponent
        } else if let fullPath, !fullPath.isEmpty {
            shortcutName = URL(string: fullPath)?.host()
        }
    }
}
