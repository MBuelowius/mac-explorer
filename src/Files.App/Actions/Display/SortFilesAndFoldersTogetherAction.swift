// Copyright (c) Files Community
// Licensed under the MIT License.

struct SortFilesAndFoldersTogetherAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SortFilesAndFoldersTogether".getLocalizedResource() }

    var description: String { "SortFilesAndFoldersTogetherDescription".getLocalizedResource() }

    var category: ActionCategory { .sorting }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    var isOn: Bool { display.sortDirectoriesAlongsideFiles }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortDirectoriesAlongsideFiles = true
        display.updateOpenTabsPreferences()
    }
}
