// Copyright (c) Files Community
// Licensed under the MIT License.

struct SortFoldersFirstAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SortFoldersFirst".getLocalizedResource() }

    var description: String { "SortFoldersFirstDescription".getLocalizedResource() }

    var category: ActionCategory { .sorting }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    var isOn: Bool { !display.sortFilesFirst && !display.sortDirectoriesAlongsideFiles }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortDirectoriesAlongsideFiles = false
        display.sortFilesFirst = false
        display.updateOpenTabsPreferences()
    }
}
