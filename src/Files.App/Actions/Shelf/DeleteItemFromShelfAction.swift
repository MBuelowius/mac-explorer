// Copyright (c) Files Community
// Licensed under the MIT License.

struct DeleteItemFromShelfAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var shelf: any IShelfContext { ioc.getRequiredService(IShelfContext.self) }

    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    var label: String { "Delete".getLocalizedResource() }

    var description: String { "DeleteItemDescription".getLocalizedFormatResource(shelf.selectedItems.count) }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Delete") }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        shelf.hasSelection && content.shellPage != nil
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(IFilesystemHelpers.self)
        try await service.deleteItemsAsync(shelf.selectedItems.map(\.path), confirmationPolicy: folders.deleteConfirmationPolicy, permanently: false, in: page)
        await page.refreshClick()
    }
}
