// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct PasteItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Paste".getLocalizedResource() }

    var description: String { "PasteItemDescription".getLocalizedResource() }

    var accessKey: String { "V" }

    var automationId: String { "InnerNavigationToolbarPasteButton" }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Paste") }

    var hotKey: HotKey { HotKey(.v, .ctrl) }

    var isExecutable: Bool {
        content.shellPage?.workingDirectory != nil
            && ![.home, .recycleBin, .searchResults, .releaseNotes, .settings].contains(content.pageType)
            && NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    // macOS: WinUI clipboard availability -> NSPasteboard file URL availability.
    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let path = page.workingDirectory else { return }
        let service = try ioc.getCommandService(UIFilesystemHelpers.self)
        try await service.pasteItemAsync(path, in: page)
    }
}
