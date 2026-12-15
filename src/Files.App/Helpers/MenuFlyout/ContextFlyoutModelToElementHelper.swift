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
                let tags = FileTagsContextMenu.items(target.selectedItems, page: target.associatedInstance)
                if needsSeparator && !tags.isEmpty { menu.addItem(.separator()); needsSeparator = false }
                tags.forEach(menu.addItem)
                continue
            case let .action(title, handler):
                let action = MenuAction(handler)
                item = NSMenuItem(title: title, action: #selector(MenuAction.invoke), keyEquivalent: "")
                item.target = action
                // The menu item keeps its target only weakly.
                item.representedObject = action
            case let .submenu(title, items, glyph):
                let submenu = self.menu(items, target: target)
                guard submenu.numberOfItems > 0 else { continue }
                item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = submenu
                item.setVisibleImage(glyph.menuImage(appearance: target.effectiveAppearance))
            }
            if needsSeparator { menu.addItem(.separator()); needsSeparator = false }
            menu.addItem(item)
        }
        return menu
    }

    private static func commandItem(_ command: any IRichCommand, target: BaseLayoutPage) -> NSMenuItem {
        let equivalent = command.menuKeyEquivalent
        let item = NSMenuItem(title: command.menuLabel, action: #selector(BaseLayoutPage.executeMenuCommand(_:)), keyEquivalent: equivalent.key)
        item.keyEquivalentModifierMask = equivalent.modifierMask
        item.target = target
        item.representedObject = command
        item.state = command.isToggle && command.isOn ? .on : .off
        item.setVisibleImage(command.glyph.menuImage(appearance: target.effectiveAppearance))
        return item
    }

    private final class MenuAction: NSObject {
        let handler: () -> Void
        init(_ handler: @escaping () -> Void) { self.handler = handler }
        @objc func invoke() { handler() }
    }
}
