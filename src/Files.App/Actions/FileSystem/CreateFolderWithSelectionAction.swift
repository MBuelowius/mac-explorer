// Copyright (c) Files Community
// Licensed under the MIT License.

struct CreateFolderWithSelectionAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "CreateFolderWithSelection".getLocalizedResource() }

    var description: String { "CreateFolderWithSelectionDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.New.Folder") }

    var isExecutable: Bool {
        content.shellPage != nil && ![.recycleBin, .zipFolder].contains(content.pageType) && content.hasSelection
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(UIFilesystemHelpers.self)
        try await service.createFolderWithSelectionAsync(content.selectedItems, in: page)
    }
}
