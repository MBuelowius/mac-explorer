// Copyright (c) Files Community
// Licensed under the MIT License.

struct FocusOtherPaneAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "FocusOtherPane".getLocalizedResource() }

    var description: String { "FocusOtherPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var hotKey: HotKey { HotKey(.right, .ctrlShift) }

    var isExecutable: Bool {
        content.isMultiPaneActive
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.paneHolder?.focusOtherPane()
    }
}
