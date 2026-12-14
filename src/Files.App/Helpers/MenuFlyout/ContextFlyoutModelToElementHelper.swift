// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

// macOS: WinUI context flyout models -> NSMenuItem targets, key equivalents, and checked states.
@MainActor
enum ContextFlyoutModelToElementHelper {
    static func menu(_ models: [ContextMenuFlyoutItemViewModel], target: BaseLayoutPage) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        var needsSeparator = false
        for model in models {
            let item: NSMenuItem
            switch model {
            case .separator:
                needsSeparator = menu.numberOfItems > 0
                continue
            case let .command(command):
                guard command.isExecutable, !command.label.isEmpty else { continue }
                item = commandItem(command, target: target)
                // macOS: like upstream's SwapLeafForSubMenu("OpenWith"), the picker leaf becomes the handler
                // submenu, and the picker itself moves to its last entry as Finder's "Other...".
                if command.code == .openItemWithApplicationPicker {
                    let other = commandItem(command, target: target)
                    other.title = "Other".getLocalizedResource() + "\u{2026}"
                    other.image = nil
                    if let submenu = ShellContextFlyoutFactory.getOpenWithItems(
                        target.selectedItems.compactMap(\.itemPath).map { URL(fileURLWithPath: $0) }, other: other) {
                        item.action = nil
                        item.submenu = submenu
                    }
                }
            case .fileTags:
                FileTagsContextMenu.items(target.selectedItems, page: target.associatedInstance).forEach(menu.addItem)
                continue
            case let .submenu(title, items):
                let submenu = self.menu(items, target: target)
                guard submenu.numberOfItems > 0 else { continue }
                item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = submenu
            }
            if needsSeparator { menu.addItem(.separator()); needsSeparator = false }
            menu.addItem(item)
        }
        return menu
    }

    private static func commandItem(_ command: any IRichCommand, target: BaseLayoutPage) -> NSMenuItem {
        let equivalent = command.menuKeyEquivalent
        let item = NSMenuItem(title: command.label, action: #selector(BaseLayoutPage.executeMenuCommand(_:)), keyEquivalent: equivalent.key)
        item.keyEquivalentModifierMask = equivalent.modifierMask
        item.target = target
        item.representedObject = command
        item.state = command.isToggle && command.isOn ? .on : .off
        if !command.glyph.themedIconStyle.isEmpty {
            item.image = image(style: command.glyph.themedIconStyle, appearance: target.effectiveAppearance)
        }
        return item
    }

    private static func image(style: String, appearance: NSAppearance) -> NSImage? {
        let icon = ThemedIcon(style: style)
        icon.appearance = appearance
        icon.frame.size = NSSize(width: 16, height: 16)
        icon.layoutSubtreeIfNeeded()
        guard let bitmap = icon.bitmapImageRepForCachingDisplay(in: icon.bounds) else { return nil }
        icon.cacheDisplay(in: icon.bounds, to: bitmap)
        let image = NSImage(size: icon.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }
}
