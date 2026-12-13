// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct PasteItemAsShortcutAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "PasteShortcut".getLocalizedResource() }

    var description: String { "PasteShortcutDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Paste") }

    var isExecutable: Bool {
        content.shellPage?.workingDirectory != nil
            && ![.home, .recycleBin, .searchResults, .releaseNotes, .settings].contains(content.pageType)
            && NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    // macOS: WinUI clipboard availability -> NSPasteboard file URL availability.
    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemShortcutHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let path = page.workingDirectory else { return }
        let service = try ioc.getCommandService(UIFilesystemShortcutHelpers.self)
        try await service.pasteItemAsShortcutAsync(path, in: page)
    }
}
