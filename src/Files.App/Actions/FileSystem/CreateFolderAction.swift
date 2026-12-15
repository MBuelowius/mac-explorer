// Copyright (c) Files Community
// Licensed under the MIT License.

struct CreateFolderAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "Folder".getLocalizedResource() }

    var description: String { "CreateFolderDescription".getLocalizedResource() }

    var accessKey: String { "F" }

    var automationId: String { "InnerNavigationToolbarNewFolderButton" }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph("\u{E8B7}") }

    var hotKey: HotKey { HotKey(.n, .ctrlShift) }

    var isExecutable: Bool {
        content.canCreateItem && window.canShowDialog
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(UIFilesystemHelpers.self)
        try await service.createFileFromDialogResultTypeAsync(.folder, nil, in: page)
    }
}
