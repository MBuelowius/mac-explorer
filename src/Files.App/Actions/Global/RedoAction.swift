// Copyright (c) Files Community
// Licensed under the MIT License.

struct RedoAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Redo".getLocalizedResource() }

    var description: String { "RedoDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var hotKey: HotKey { HotKey(.z, .ctrlShift) }

    var isExecutable: Bool {
        content.shellPage?.storageHistoryHelpers != nil && content.pageType != .searchResults
    }

    func executeAsync(_ parameter: Any?) async throws {
        _ = await content.shellPage?.storageHistoryHelpers?.tryRedo()
    }
}
