// Copyright (c) Files Community
// Licensed under the MIT License.

struct CreateShortcutAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "CreateShortcut".getLocalizedResource() }

    var description: String { "CreateShortcutDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var extendedLabel: String { "CreateShortcutWithSelection".getLocalizedResource() }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.URL") }

    var isExecutable: Bool {
        content.canCreateItem && window.canShowDialog
    }

    // macOS: Windows shortcuts -> the file operations service’s macOS alias creation.
    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemShortcutHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(UIFilesystemShortcutHelpers.self)
        try await service.createShortcutAsync(content.selectedItems, in: page)
    }
}
