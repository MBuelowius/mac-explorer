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
}
