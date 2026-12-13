// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class WidgetDriveCardItem: WidgetCardItem {
    let drive: DriveItem
    let thumbnail: NSImage

    init(_ drive: DriveItem) {
        self.drive = drive
        // macOS: shell volume thumbnail -> NSWorkspace volume icon.
        thumbnail = NSWorkspace.shared.icon(forFile: drive.id)
        super.init(path: drive.id, item: drive)
    }

    var showStorageSettings: Bool { drive.type == .fixed && drive.percentageUsed >= 90 }
}
