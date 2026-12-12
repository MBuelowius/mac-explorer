// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct EditInNotepadAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "EditInNotepad".getLocalizedResource().replacingOccurrences(of: "Notepad", with: "TextEdit") }

    var description: String { "EditInNotepadDescription".getLocalizedResource().replacingOccurrences(of: "Notepad", with: "TextEdit") }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E70F}") }

    var isExecutable: Bool {
        ![.recycleBin, .zipFolder].contains(content.pageType) && content.hasSelection && content.selectedItems.allSatisfy {
            ["bat", "ahk", "cmd"].contains(URL(fileURLWithPath: $0.itemPath ?? "").pathExtension.lowercased())
        }
    }

    // macOS: Notepad -> TextEdit for the selected script files.
    func executeAsync(_ parameter: Any?) async throws {
        let paths = try content.selectedItems.map { URL(fileURLWithPath: try $0.getRequiredPath()) }
        guard let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try await NSWorkspace.shared.open(paths, withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }
}
