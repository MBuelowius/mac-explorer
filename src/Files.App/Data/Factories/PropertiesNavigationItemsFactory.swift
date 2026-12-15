// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

@MainActor
enum PropertiesNavigationItemsFactory {
    // macOS: code signatures live on app bundles, frameworks and Mach-O files rather than on Windows' signable extensions.
    private static let signableExtensions: Set<String> = [".dylib", ".so", ".pkg", ".mpkg", ".dmg", ".kext"]

    static func initialize(_ item: Any) -> [PropertiesNavigationItem] {
        var items: [PropertiesNavigationItem] = [
            createNavigationItem(.general, "General", "App.ThemedIcons.Properties.General"),
            createNavigationItem(.signatures, "Signatures", "App.ThemedIcons.Properties.Signatures"),
            createNavigationItem(.security, "Security", "App.ThemedIcons.Properties.Security"),
            createNavigationItem(.hashes, "Hashes", "App.ThemedIcons.Properties.Hashes"),
            createNavigationItem(.shortcut, "Shortcut", "App.ThemedIcons.Properties.Shortcut"),
            createNavigationItem(.details, "Details", "App.ThemedIcons.Properties.Info"),
            createNavigationItem(.customization, "Customization", "App.ThemedIcons.Properties.CustomizeFolder")
        ]
        // macOS: the Library (#2) and Compatibility (#1) pages have no Mac equivalent and are never added.

        func remove(_ type: PropertiesNavigationViewItemType) { items.removeAll { $0.itemType == type } }

        if let listedItems = item as? [ListedItem] {
            if !listedItems.allSatisfy({ !$0.isFolder || $0.isArchive }) { remove(.details) }
            for type in [PropertiesNavigationViewItemType.shortcut, .security, .customization, .hashes, .signatures] { remove(type) }
        } else if let listedItem = item as? ListedItem {
            let isFolder = listedItem.isFolder
            let isRecycleBinItem = listedItem.isRecycleBinItem
            let ext = listedItem.fileExtension?.lowercased() ?? ""
            if isRecycleBinItem { remove(.security) }
            if (isFolder && !listedItem.isArchive) || isRecycleBinItem { remove(.hashes) }
            if (isFolder && !listedItem.isArchive) || isRecycleBinItem { remove(.details) }
            // macOS: NSWorkspace sets a custom icon on any file, not only on folders and shortcuts.
            if isRecycleBinItem { remove(.customization) }
            let isSignable = listedItem.isPackage || signableExtensions.contains(ext) || listedItem.isExecutable
            if isRecycleBinItem || !isSignable { remove(.signatures) }
            if !listedItem.isShortcut { remove(.shortcut) }
        } else if item is DriveItem {
            for type in [PropertiesNavigationViewItemType.hashes, .shortcut, .details, .customization, .signatures] { remove(type) }
        }
        return items
    }

    private static func createNavigationItem(_ itemType: PropertiesNavigationViewItemType, _ textKey: String,
                                             _ iconStyleKey: String) -> PropertiesNavigationItem {
        PropertiesNavigationItem(itemType: itemType, text: textKey.getLocalizedResource(), iconStyle: iconStyleKey)
    }
}
