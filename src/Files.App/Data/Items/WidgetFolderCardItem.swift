// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class WidgetFolderCardItem: WidgetCardItem {
    let text: String
    let isPinned: Bool
    let thumbnail: NSImage

    init(path: String, isPinned: Bool) {
        text = FileManager.default.displayName(atPath: path)
        self.isPinned = isPinned
        // macOS: IShellItem icon thumbnail -> NSWorkspace file icon.
        thumbnail = NSWorkspace.shared.icon(forFile: path)
        super.init(path: path)
    }
}
