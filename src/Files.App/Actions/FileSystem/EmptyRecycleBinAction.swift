// Copyright (c) Files Community
// Licensed under the MIT License.

struct EmptyRecycleBinAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var trash: any IStorageTrashBinService { ioc.getRequiredService(IStorageTrashBinService.self) }

    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    var label: String { "EmptyRecycleBin".getLocalizedResource() }

    var description: String { "EmptyRecycleBinDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Delete") }

    var isExecutable: Bool {
        window.canShowDialog && ((content.pageType == .recycleBin && content.hasItem) || trash.hasItems())
    }

    var isServiceAvailable: Bool { folders.deleteConfirmationPolicy == .never || ioc.isServiceRegistered(IDialogService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        if folders.deleteConfirmationPolicy != .never {
            let dialog = try ioc.getCommandService(IDialogService.self)
            guard try await dialog.confirmAsync(title: "ConfirmEmptyBinDialogTitle".getLocalizedResource(),
                                                  message: "ConfirmEmptyBinDialogContent".getLocalizedResource()) else { return }
        }
        let trash = trash
        try await StatusCenterHelper.runOperation(ioc.getRequiredService(StatusCenterViewModel.self), {
            StatusCenterHelper.addCard_EmptyRecycleBin($0, $1, itemsCount: $2, totalSize: $3, cancel: $4)
        }) { _ in try await trash.emptyTrashBin() }
    }
}
