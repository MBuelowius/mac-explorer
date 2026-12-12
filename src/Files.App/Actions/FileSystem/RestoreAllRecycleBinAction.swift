// Copyright (c) Files Community
// Licensed under the MIT License.

struct RestoreAllRecycleBinAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    private var trash: any IStorageTrashBinService { ioc.getRequiredService(IStorageTrashBinService.self) }

    var label: String { "RestoreAllItems".getLocalizedResource() }

    var description: String { "RestoreAllRecycleBinDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.RestoreDeleted") }

    var isExecutable: Bool {
        window.canShowDialog && trash.hasItems()
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IDialogService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        let dialog = try ioc.getCommandService(IDialogService.self)
        guard try await dialog.confirmAsync(title: "ConfirmRestoreBinDialogTitle".getLocalizedResource(),
                                              message: "ConfirmRestoreBinDialogContent".getLocalizedResource()) else { return }
        _ = try await trash.restoreAllTrashesAsync()
    }
}
