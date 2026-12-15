// Copyright (c) Files Community
// Licensed under the MIT License.

struct RedoAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Redo".getLocalizedResource() }

    var description: String { "RedoDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    // macOS: Ctrl+Y -> Cmd+Shift+Z, the standard Redo in every Mac Edit menu.
    var hotKey: HotKey { HotKey(.z, .ctrlShift) }

    var isExecutable: Bool {
        content.shellPage?.storageHistoryHelpers?.canRedo() == true && content.pageType != .searchResults
    }

    func executeAsync(_ parameter: Any?) async throws {
        _ = await content.shellPage?.storageHistoryHelpers?.tryRedo()
    }
}
