// Copyright (c) Files Community
// Licensed under the MIT License.

struct RenameAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Rename".getLocalizedResource() }

    var description: String { "RenameDescription".getLocalizedResource() }

    var accessKey: String { "M" }

    var automationId: String { "InnerNavigationToolbarRenameButton" }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Rename") }

    var hotKey: HotKey { HotKey(.enter) }

    var isExecutable: Bool {
        content.shellPage != nil && content.hasSelection && ![.none, .home, .recycleBin, .zipFolder, .releaseNotes, .settings].contains(content.pageType)
    }

    var isServiceAvailable: Bool { content.selectedItems.count < 2 || ioc.isServiceRegistered(IDialogService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        if content.selectedItems.count > 1 {
            let service = try ioc.getCommandService(IDialogService.self)
            try await service.showBulkRenameDialog(content.selectedItems, in: page)
        } else {
            page.startRename()
        }
    }
}
