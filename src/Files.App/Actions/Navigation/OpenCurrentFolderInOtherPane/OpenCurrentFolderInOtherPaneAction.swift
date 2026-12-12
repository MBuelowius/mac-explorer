// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct OpenCurrentFolderInOtherPaneAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "OpenCurrentFolderInOtherPane".getLocalizedResource() }

    var description: String { "OpenCurrentFolderInOtherPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var isExecutable: Bool {
        content.pageType != .recycleBin && content.isMultiPaneActive
            && content.shellPage?.workingDirectory?.isEmpty == false
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let path = page.workingDirectory, !path.isEmpty else { return }
        page.paneHolder?.openInOtherPane(path)
    }
}
