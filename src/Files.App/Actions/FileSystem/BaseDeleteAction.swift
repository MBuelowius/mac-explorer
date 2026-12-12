// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class BaseDeleteAction: IAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }
    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var category: ActionCategory { .fileSystem }
    var glyph: RichGlyph { .none }
    var hotKey: HotKey { .none }
    var secondHotKey: HotKey { .none }
    var accessKey: String { "" }
    var automationId: String { "" }
    var isExecutable: Bool {
        content.hasSelection && content.shellPage?.isRenamingItem == false && window.canShowDialog
    }
    var permanently: Bool { false }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(IFilesystemHelpers.self)
        let paths = try content.selectedItems.map { try $0.getRequiredPath() }
        try await service.deleteItemsAsync(paths, confirmationPolicy: folders.deleteConfirmationPolicy, permanently: permanently, in: page)
        await page.refreshClick()
    }
}
