// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Testing
@testable import FilesApp

@Suite
@MainActor
struct CommandManagerTests {
    @Test
    func hotKeysRoundTripWithMacModifiers() throws {
        let hotKey = HotKey.parse("Ctrl+Alt+Shift+C", localized: false)
        #expect(hotKey.localizedLabel == "Option+Shift+Cmd+C")
        #expect(HotKey.parse(hotKey.localizedLabel) == hotKey)
        #expect(HotKey.parse(hotKey.rawLabel, localized: false) == hotKey)
        let menu = try #require(hotKey.menuKeyEquivalent)
        #expect(menu.key == "c")
        #expect(menu.modifierMask == [.option, .shift, .command])

        let collection = HotKeyCollection.parse("Ctrl+OemComma Shift+F3", localized: false)
        #expect(HotKeyCollection.parse(collection.rawLabel, localized: false) == collection)
        #expect(HotKeyCollection.parse(collection.localizedLabel) == collection)
        #expect(HotKey.parse("Win+E", localized: false).menuKeyEquivalent == nil)
        #expect(HotKeyCollection.parse("Win+E", localized: false).isEmpty)
    }

    @Test
    func resolvesAndExecutesFromWindowContext() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let commands = ioc.getRequiredService(ICommandManager.self)
        let command = commands[.newWindow]
        #expect(command.code == .newWindow)
        #expect(command === commands["newwindow"])
        #expect(!command.isExecutable)
        let modifiable = ioc.getRequiredService(IModifiableCommandManager.self)
        #expect(modifiable[.newWindow] === command)
        #expect(modifiable[.deleteItem] !== commands[.deleteItem])

        var openedPaths: [String?] = []
        let context = ioc.getRequiredService(IWindowContext.self)
        context.openNewWindowHandler = { path in openedPaths.append(path) }
        #expect(command.isExecutable)
        try await command.executeAsync()
        #expect(openedPaths == [nil])
        context.openNewWindowHandler = nil
        #expect(!command.isExecutable)
    }

    @Test
    func customBindingReplacesDefaultAndResets() {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = ioc.getRequiredService(IActionsSettingsService.self)
        let commands = ioc.getRequiredService(ICommandManager.self)
        let command = commands[.openSettings]
        let original = HotKey(.oemComma, .ctrl)
        let custom = HotKey(.j, .ctrlAltShift)
        #expect(commands[original] === command)

        settings.actionsV2 = [ActionWithParameterItem(commandCode: "OpenSettings", keyBinding: custom.rawLabel)]
        #expect(command.isCustomHotKeys)
        #expect(command.menuKeyEquivalent.key == "j")
        #expect(command.menuKeyEquivalent.modifierMask == [.command, .option, .shift])
        #expect(commands[custom] === command)
        #expect(commands[original] === commands.none)
        #expect(command.defaultHotKeys.contains(original))

        let otherDefault = commands[.newWindow].defaultHotKeys[0]
        settings.actionsV2 = [ActionWithParameterItem(commandCode: "OpenSettings", keyBinding: otherDefault.rawLabel)]
        #expect(commands[otherDefault] === command)
        #expect(commands[.newWindow].menuKeyEquivalent.key.isEmpty)

        settings.actionsV2 = [ActionWithParameterItem(commandCode: "OpenSettings", keyBinding: "")]
        #expect(command.hotKeys.isEmpty)
        settings.actionsV2 = nil
        #expect(!command.isCustomHotKeys)
        #expect(commands[original] === command)
    }

    @Test
    func quickLookItemsKeepPositionAndWrap() {
        var items = PreviewPopupService.Items()
        items.update(paths: ["/a", "/b", "/c"], current: "/b")
        #expect(items.urls.map(\.path) == ["/a", "/b", "/c"])
        #expect(items.index == 1)
        items.step(PreviewPopupService.Items.delta(forKeyCode: 124)!)
        items.step(PreviewPopupService.Items.delta(forKeyCode: 125)!)
        #expect(items.index == 0)
        items.step(PreviewPopupService.Items.delta(forKeyCode: 123)!)
        #expect(items.index == 2)
        items.update(paths: ["/d", "/c"], current: nil)
        #expect(items.index == 1)
        items.update(paths: ["/e"], current: nil)
        #expect(items.index == 0)
        #expect(PreviewPopupService.Items.delta(forKeyCode: 49) == nil)
    }

    @Test
    func shareEligibilityFollowsUpstream() {
        func item(_ path: String, folder: Bool = false, hidden: Bool = false) -> ListedItem {
            let item = ListedItem()
            item.itemPath = path
            item.primaryItemAttribute = folder ? .folder : .file
            item.isHiddenItem = hidden
            return item
        }
        #expect(MacOSShareItemHelpers.isItemShareable(item("/tmp/a.txt")))
        #expect(MacOSShareItemHelpers.isItemShareable(item("/tmp/a.zip", folder: true)))
        #expect(!MacOSShareItemHelpers.isItemShareable(item("/tmp/folder", folder: true)))
        #expect(!MacOSShareItemHelpers.isItemShareable(item("/tmp/.hidden", hidden: true)))
        let shortcut = ShortcutItem()
        shortcut.itemPath = "/tmp/alias"
        #expect(!MacOSShareItemHelpers.isItemShareable(shortcut))
    }

    @Test
    func actionsPageStoresRawBindingsAndDetectsConflicts() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = ioc.getRequiredService(IActionsSettingsService.self)
        let commands = ioc.getRequiredService(ICommandManager.self)
        let viewModel = ActionsViewModel(actionsSettingsService: settings, commandManager: commands)
        let copy = try #require(viewModel.validActionItems.first { $0.commandCode == .copyItem })
        var stored: [String] { (settings.actionsV2 ?? []).map { "\($0.commandCode):\($0.keyBinding)" } }

        copy.localizedKeyBindingLabel = "Cmd+V"
        viewModel.save(copy)
        #expect(viewModel.isAlreadyUsedTeachingTipOpened && settings.actionsV2 == nil)

        copy.localizedKeyBindingLabel = "Option+Shift+Cmd+K"
        viewModel.save(copy)
        #expect(stored == ["CopyItem:Alt+Ctrl+Shift+K"] && !copy.isDefinedByDefault)
        #expect(commands[HotKey(.k, [.ctrl, .alt, .shift])] === commands[.copyItem])

        copy.localizedKeyBindingLabel = "Option+Shift+Cmd+J"
        viewModel.save(copy)
        #expect(stored == ["CopyItem:Alt+Ctrl+Shift+J"])

        copy.localizedKeyBindingLabel = "Cmd+C"
        viewModel.save(copy)
        #expect(stored.isEmpty && copy.isDefinedByDefault)

        viewModel.delete(copy)
        #expect(stored == ["CopyItem:"] && commands[.copyItem].hotKeys.isEmpty)
        #expect(!viewModel.validActionItems.contains { $0 === copy })

        viewModel.selectedActionItem = viewModel.allActionItems.first { $0.commandCode == .copyItem }
        viewModel.selectedActionItem?.localizedKeyBindingLabel = "Option+Cmd+K"
        viewModel.addNewKeyBinding()
        #expect(stored == ["CopyItem:Alt+Ctrl+K"] && viewModel.filteredActionItems.first?.keyBinding == HotKey(.k, [.ctrl, .alt]))

        viewModel.filterItems("zzz no such action")
        #expect(viewModel.filteredActionItems.isEmpty)
        viewModel.restoreDefaults()
        #expect(settings.actionsV2 == nil && commands[.copyItem].hotKeys.contains(HotKey(.c, .ctrl)))
    }

    @Test
    func menuBarReachesEveryCommandWithSymbolsAndDistinctShortcuts() {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        var reached: Set<CommandCodes> = [.undo, .redo, .cutItem, .copyItem, .pasteItem, .selectAll] // Edit's responder-chain items
        var shortcuts: [String] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if let code = (item.representedObject as? App.MenuCommand)?.command.code {
                    reached.insert(code)
                    // AppKit's own items (About, Hide) keep its automatic image choice.
                    if #available(macOS 27, *), item.image != nil { #expect(item.preferredImageVisibility == .visible) }
                }
                if !item.keyEquivalent.isEmpty { shortcuts.append("\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)") }
                if let submenu = item.submenu { walk(submenu) }
            }
        }
        let bar = App.makeMenuBar(ioc: ioc).bar
        walk(bar)
        // No window, so nothing in Go > Git can run and its parent greys out.
        #expect(bar.item(withTitle: "Go")?.submenu?.item(withTitle: "Git")?.isEnabled == false)

        // Variants bound to the right-clicked Home, sidebar, shelf or tab item; Close all tabs, which Close Window covers;
        // the New item dialog, whose choices File > New lists; and Toggle full screen, which AppKit's Enter Full Screen replaces.
        let contextOnly: Set<CommandCodes> = [
            .copyItemFromHome, .openInNewPaneFromHome, .openInNewTabFromHome, .openInNewWindowFromHome, .openInOtherPaneFromHome,
            .openTerminalFromHome, .copyItemFromSidebar, .openInNewPaneFromSidebar, .openInNewTabFromSidebar,
            .openInNewWindowFromSidebar, .openInOtherPaneFromSidebar, .openTerminalFromSidebar, .copyItemFromShelf,
            .cutItemFromShelf, .deleteItemFromShelf, .closeTabsToTheLeftSelected, .closeTabsToTheRightSelected, .closeAllTabs,
            .addItem, .toggleFullScreen
        ]
        let commands = ioc.getRequiredService(ICommandManager.self).all.filter { $0.code != .none }
        let missing = commands.map(\.code).filter { !reached.contains($0) && !contextOnly.contains($0) }
        #expect(missing.isEmpty, Comment(rawValue: "\(missing)"))
        #expect(Set(shortcuts).count == shortcuts.count, Comment(rawValue: "\(shortcuts.sorted())"))
        for command in commands where !command.glyph.isNone {
            #expect(command.glyph.menuImage()?.isTemplate == true, Comment(rawValue: command.code.rawValue))
        }
    }
}
