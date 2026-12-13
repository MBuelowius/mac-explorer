// Copyright (c) Files Community
// Licensed under the MIT License.

struct FlattenFolderAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var general: any IGeneralSettingsService { ioc.getRequiredService(IGeneralSettingsService.self) }

    var label: String { "FlattenFolder".getLocalizedResource() }

    var description: String { "FlattenFolderDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Folder") }

    var isExecutable: Bool {
        general.showFlattenOptions && content.shellPage != nil && content.selectedItem.map { $0.isFolder && !$0.isArchive } == true
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(UIFilesystemShortcutHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.selectedItem?.itemPath else { return }
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(UIFilesystemShortcutHelpers.self)
        try await service.flattenFolderAsync(path, in: page)
    }
}
