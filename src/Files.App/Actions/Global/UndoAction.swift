// Copyright (c) Files Community
// Licensed under the MIT License.

struct UndoAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Undo".getLocalizedResource() }

    var description: String { "UndoDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var hotKey: HotKey { HotKey(.z, .ctrl) }

    var isExecutable: Bool {
        content.shellPage?.storageHistoryHelpers?.canUndo() == true && content.pageType != .searchResults
    }

    func executeAsync(_ parameter: Any?) async throws {
        _ = await content.shellPage?.storageHistoryHelpers?.tryUndo()
    }
}
