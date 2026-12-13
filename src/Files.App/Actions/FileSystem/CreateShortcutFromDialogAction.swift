// Copyright (c) Files Community
// Licensed under the MIT License.

struct CreateShortcutFromDialogAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "Shortcut".getLocalizedResource() }

    var description: String { "CreateShortcutFromDialogDescription".getLocalizedResource() }

    var extendedLabel: String { "CreateShortcut".getLocalizedResource() }

    var accessKey: String { "S" }

    var automationId: String { "InnerNavigationToolbarNewShortcutButton" }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph("\u{E71B}") }

    var isExecutable: Bool {
        content.canCreateItem && window.canShowDialog
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemShortcutHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(UIFilesystemShortcutHelpers.self)
        try await service.createShortcutFromDialogAsync(in: page)
    }
}
