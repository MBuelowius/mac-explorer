// Copyright (c) Files Community
// Licensed under the MIT License.

struct AddItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "BaseLayoutContextFlyoutNew_Label".getLocalizedResource() }

    var description: String { "AddItemDescription".getLocalizedResource() }

    var extendedLabel: String { description }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.New.Item") }

    var hotKey: HotKey { HotKey(.i, .ctrlShift) }

    var isExecutable: Bool {
        content.canCreateItem
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IDialogService.self) && ioc.isServiceRegistered(UIFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let viewModel = AddItemDialogViewModel()
        _ = await (try ioc.getCommandService(IDialogService.self)).showDialogAsync(viewModel)
        if viewModel.resultType.itemType == .shortcut {
            try await ioc.getRequiredService(ICommandManager.self).createShortcutFromDialog.executeAsync(nil)
        } else if viewModel.resultType.itemType != .cancel {
            try await ioc.getCommandService(UIFilesystemHelpers.self).createFileFromDialogResultTypeAsync(
                viewModel.resultType.itemType, viewModel.resultType.itemInfo, in: page)
        }
    }
}
