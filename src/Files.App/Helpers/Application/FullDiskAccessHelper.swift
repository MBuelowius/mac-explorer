// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: Windows lets Files read every folder and the Recycle Bin by default. macOS keeps the Trash, Mail, Safari and other
// app data behind Full Disk Access, which an app cannot request in code; it can only detect it and open the setting.
@MainActor
enum FullDiskAccessHelper {
    // Listing the Trash fails with EPERM until the user turns Full Disk Access on, so it doubles as the check.
    static var isGranted: Bool {
        (try? FileManager.default.contentsOfDirectory(
            atPath: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash").path)) != nil
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    // Asked on every launch until granted, because without it the Trash and protected folders show up empty.
    static func requestIfNeeded(in window: NSWindow) {
        guard !isGranted else { return }
        let alert = NSAlert()
        alert.messageText = "MacOS.FullDiskAccessTitle".getLocalizedResource()
        alert.informativeText = "MacOS.FullDiskAccessDescription".getLocalizedResource()
        alert.addButton(withTitle: "MacOS.OpenSystemSettings".getLocalizedResource())
        alert.addButton(withTitle: "MacOS.NotNow".getLocalizedResource())
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { openSystemSettings() }
        }
    }
}
