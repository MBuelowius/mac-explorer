// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
protocol IRichCommand: AnyObject {
    var code: CommandCodes { get }
    var label: String { get }
    var extendedLabel: String { get }
    var labelWithHotKey: String { get }
    var automationName: String { get }
    var description: String { get }
    var glyph: RichGlyph { get }
    var isCustomHotKeys: Bool { get }
    var hotKeyText: String? { get }
    var accessKey: String { get }
    var hotKeys: HotKeyCollection { get set }
    var defaultHotKeys: HotKeyCollection { get }
    var isToggle: Bool { get }
    var isOn: Bool { get }
    var isExecutable: Bool { get }
    var isAccessibleGlobally: Bool { get }
    var automationId: String { get }
    var category: ActionCategory { get }
    func executeAsync(_ parameter: Any?) async throws
    func setIsOn(_ isOn: Bool) async throws
}

extension IRichCommand {
    var labelWithHotKey: String { hotKeyText.map { "\(label) (\($0))" } ?? label }
    var automationName: String { label }
    var hotKeyText: String? {
        let text = hotKeys.localizedLabel
        return text.isEmpty ? nil : text
    }

    // macOS: WinUI accelerators -> the first visible AppKit menu key equivalent.
    var menuKeyEquivalent: (key: String, modifierMask: NSEvent.ModifierFlags) {
        hotKeys.lazy.filter(\.isVisible).compactMap(\.menuKeyEquivalent).first ?? ("", [])
    }

    // macOS: WinUI menu items carry no ellipsis -> AppKit titles end in one when the command asks for more input first,
    // and Help is named after the app, as in every Mac Help menu.
    var menuLabel: String {
        let asksForInput: Set<CommandCodes> = [
            .openSettings, .customizeColumns, .customizeToolbar, .createFolder, .createFile, .createShortcutFromDialog,
            .createFolderWithSelection, .compressIntoArchive, .decompressArchive, .emptyRecycleBin, .deleteItemPermanently,
            .shareItem, .gitClone
        ]
        if code == .openHelp {
            return String(format: "MacOS.ApplicationHelp".getLocalizedResource(), "MacOS.ApplicationName".getLocalizedResource())
        }
        return asksForInput.contains(code) && !label.hasSuffix("\u{2026}") ? label + "\u{2026}" : label
    }

    func executeAsync() async throws { try await executeAsync(nil) }

    func setIsOn(_ isOn: Bool) async throws {
        if isToggle, self.isOn != isOn { try await executeAsync() }
    }
}

struct CommandServiceUnavailable: LocalizedError {
    let service: String

    var errorDescription: String? { "This command is unavailable." }
}
