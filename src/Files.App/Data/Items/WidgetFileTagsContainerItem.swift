// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesStorage

@MainActor
struct WidgetFileTagsContainerItem {
    let uid: String
    let name: String
    let color: NSColor?
    let tags: [WidgetFileTagCardItem]

    init(uid: String, name: String, color: String, items: [TaggedItemModel]) {
        self.uid = uid
        self.name = name
        let hex = color.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        self.color = UInt32(hex, radix: 16).map { NSColor(argb: hex.count == 6 ? $0 | 0xFF000000 : $0) }
        // macOS: Windows image service -> NSWorkspace icons for the tagged paths.
        tags = items.map {
            let item = $0.storable
            return WidgetFileTagCardItem(path: item.id, isFolder: item is any IFolder, name: item.name,
                                         icon: NSWorkspace.shared.icon(forFile: item.id))
        }
    }
}
