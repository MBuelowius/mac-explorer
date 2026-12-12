// Copyright (c) Files Community
// Licensed under the MIT License.

struct SortFilesFirstAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SortFilesFirst".getLocalizedResource() }

    var description: String { "SortFilesFirstDescription".getLocalizedResource() }

    var category: ActionCategory { .sorting }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    var isOn: Bool { display.sortFilesFirst && !display.sortDirectoriesAlongsideFiles }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortDirectoriesAlongsideFiles = false
        display.sortFilesFirst = true
        display.updateOpenTabsPreferences()
    }
}
