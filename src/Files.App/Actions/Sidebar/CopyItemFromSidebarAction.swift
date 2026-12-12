// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct CopyItemFromSidebarAction: IAction {
    unowned let ioc: Ioc

    private var sidebar: any ISidebarContext { ioc.getRequiredService(ISidebarContext.self) }

    var label: String { "Copy".getLocalizedResource() }

    var description: String { "CopyItemDescription".getLocalizedFormatResource(1) }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Copy") }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        sidebar.rightClickedItem?.menuOptions?.isLocationItem == true && sidebar.rightClickedItem?.path?.hasPrefix("/") == true
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = sidebar.rightClickedItem?.path else { return }
        try BaseTransferItemAction.copy([path])
    }
}
