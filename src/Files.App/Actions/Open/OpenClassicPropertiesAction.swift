// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

struct OpenClassicPropertiesAction: IAction {
    unowned let ioc: Ioc

    private var context: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    // macOS: File Explorer's properties dialog -> Finder's Get Info window.
    var label: String { "MacOS.OpenClassicProperties".getLocalizedResource() }

    var description: String { "MacOS.OpenClassicPropertiesDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Properties") }

    var hotKey: HotKey { HotKey(.enter, .altShift) }

    var isExecutable: Bool {
        ![.home, .releaseNotes, .settings].contains(context.pageType)
            && (context.hasSelection && context.selectedItems.count == 1 || !context.hasSelection && context.pageType != .searchResults)
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let itemPath = context.hasSelection ? context.selectedItem?.itemPath : context.folder?.itemPath else { return }
        executeShellCommand(itemPath)
    }

    // macOS: ShellExecuteEx with the "properties" verb -> Finder's "Show Info" service, which opens Get Info for the
    // file on the pasteboard without bringing Finder's other windows forward.
    private func executeShellCommand(_ itemPath: String) {
        let pasteboard = NSPasteboard(name: .init("local.mac-explorer.showInfo"))
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: itemPath) as NSURL])
        NSPerformService("Finder/Show Info", pasteboard)
    }
}
