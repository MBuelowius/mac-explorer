// Copyright (c) Files Community
// Licensed under the MIT License.

struct PinFolderToSidebarAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var quickAccess: any IQuickAccessService { ioc.getRequiredService(IQuickAccessService.self) }

    var label: String { "PinFolderToSidebar".getLocalizedResource() }

    var description: String { "PinFolderToSidebarDescription".getLocalizedFormatResource(content.hasSelection ? content.selectedItems.count : 1) }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.FavoritePin") }

    var isExecutable: Bool {
        content.pageType != .recycleBin && !items.isEmpty && items.allSatisfy {
            guard let path = $0.itemPath else { return false }
            return !quickAccess.isItemPinned(path) && $0.isFolder && !$0.isArchive
        }
    }

    private var items: [ListedItem] {
        content.hasSelection ? content.selectedItems : [content.folder].compactMap { $0 }
    }

    func executeAsync(_ parameter: Any?) async throws {
        try await quickAccess.pinToSidebarAsync(items.map { try $0.getRequiredPath() })
    }
}
