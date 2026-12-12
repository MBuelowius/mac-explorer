// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct RemoveTagsAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "RemoveTags".getLocalizedResource() }

    var description: String { "RemoveTagsDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var isExecutable: Bool {
        window.canShowDialog && ![.recycleBin, .home, .none].contains(content.pageType)
            && content.selectedItems.contains(where: \.hasTags)
    }

    func executeAsync(_ parameter: Any?) async throws {
        let page = content.shellPage
        for item in content.selectedItems where item.hasTags {
            try await item.setFileTagsAsync([])
        }
        await page?.refreshTagGroups()
    }
}
