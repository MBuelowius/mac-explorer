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
                let equivalent = command.menuKeyEquivalent
                item = NSMenuItem(title: command.label, action: #selector(BaseLayoutPage.executeMenuCommand(_:)), keyEquivalent: equivalent.key)
                item.keyEquivalentModifierMask = equivalent.modifierMask
                item.target = target
                item.representedObject = command
                item.state = command.isToggle && command.isOn ? .on : .off
                if !command.glyph.themedIconStyle.isEmpty {
                    item.image = image(style: command.glyph.themedIconStyle, appearance: target.effectiveAppearance)
                }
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
