// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation
import UniformTypeIdentifiers

// macOS: icons come from Windows DLL, EXE and ICO resources picked by index, and plain images must be converted to
// .ico first. NSWorkspace.setIcon takes any image, so a picked image is used as is and a picked app, document or
// folder lends its own icon; there is no icon index list and no conversion step.
@MainActor
@Observable
final class CustomizationViewModel {
    private let appInstance: any IShellPage
    private let selectedItemPath: String?
    private var isIconChanged = false
    private let isFolder: Bool

    // The icon Finder shows once the custom one is removed.
    var defaultIcon: NSImage {
        NSWorkspace.shared.icon(for: isFolder ? .folder
            : UTType(filenameExtension: ((selectedItemPath ?? "") as NSString).pathExtension) ?? .data)
    }

    var iconResourceItemPath: String? {
        didSet {
            guard let iconResourceItemPath, FileManager.default.fileExists(atPath: iconResourceItemPath) else { return }
            selectedIcon = UTType(filenameExtension: (iconResourceItemPath as NSString).pathExtension)?.conforms(to: .image) == true
                ? NSImage(contentsOfFile: iconResourceItemPath)
                : NSWorkspace.shared.icon(forFile: iconResourceItemPath)
        }
    }

    // nil restores the default icon.
    var selectedIcon: NSImage? {
        didSet { isIconChanged = true }
    }

    init?(_ appInstance: any IShellPage, _ baseProperties: BaseProperties?) {
        guard let item = (baseProperties as? FileProperties)?.item ?? (baseProperties as? FolderProperties)?.item else { return nil }
        self.appInstance = appInstance
        selectedItemPath = item.itemPath
        isFolder = item.isFolder
        selectedIcon = selectedItemPath.map { NSWorkspace.shared.icon(forFile: $0) }
    }

    func restoreDefaultIcon() {
        iconResourceItemPath = nil
        selectedIcon = nil
    }

    func openFilePicker(_ window: NSWindow) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let path = panel.url?.path { self?.iconResourceItemPath = path }
        }
    }

    // macOS: returns true when nothing changed, because this port keeps the window open after a failed save.
    func updateIcon() async -> Bool {
        guard isIconChanged, let selectedItemPath else { return true }
        guard NSWorkspace.shared.setIcon(selectedIcon, forFile: selectedItemPath, options: []) else { return false }
        await appInstance.refreshClick()
        return true
    }
}
