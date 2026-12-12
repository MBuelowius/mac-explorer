// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct CopyItemPathWithQuotesAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "CopyItemPathWithQuotes".getLocalizedResource() }

    var description: String { "CopyItemPathWithQuotesDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.CopyAsPath") }

    var hotKey: HotKey { HotKey(.c, .ctrlAltShift) }

    var isExecutable: Bool {
        content.hasSelection
    }

    // macOS: WinUI DataPackage text -> NSPasteboard string.
    func executeAsync(_ parameter: Any?) async throws {
        let paths = content.selectedItems.compactMap(\.itemPath)
        guard !paths.isEmpty else { return }
        let text = paths.map { "\"" + $0 + "\"" }.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { throw CocoaError(.fileWriteUnknown) }
    }
}
