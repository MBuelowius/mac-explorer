// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct PasteItemToSelectionAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "PasteToSelectedFolder".getLocalizedResource() }

    var description: String { "PasteItemToSelectionDescription".getLocalizedResource() }

    var accessKey: String { "V" }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Paste") }

    var hotKey: HotKey { HotKey(.v, .ctrlShift) }

    var isExecutable: Bool {
        content.shellPage?.workingDirectory != nil
            && ![.home, .recycleBin, .searchResults, .releaseNotes, .settings].contains(content.pageType)
            && NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            && (!content.hasSelection || (content.selectedItem?.isFolder == true && window.canShowDialog))
    }

    // macOS: WinUI clipboard availability -> NSPasteboard file URL availability.
    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let path = content.selectedItem?.itemPath ?? page.workingDirectory else { return }
        let service = try ioc.getCommandService(UIFilesystemHelpers.self)
        try await service.pasteItemAsync(path, in: page)
    }
}
