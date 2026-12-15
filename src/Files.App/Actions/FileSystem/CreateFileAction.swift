// Copyright (c) Files Community
// Licensed under the MIT License.

struct CreateFileAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "File".getLocalizedResource() }

    var description: String { "NewFile".getLocalizedResource() }

    var accessKey: String { "I" }

    var automationId: String { "File" }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph("\u{E7C3}") }

    var isExecutable: Bool {
        content.canCreateItem && window.canShowDialog
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(UIFilesystemHelpers.self)
        try await service.createFileFromDialogResultTypeAsync(.file, nil, in: page)
    }
}
