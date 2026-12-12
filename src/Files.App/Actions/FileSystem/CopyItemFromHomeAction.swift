// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct CopyItemFromHomeAction: IAction {
    unowned let ioc: Ioc

    private var home: any IHomePageContext { ioc.getRequiredService(IHomePageContext.self) }

    var label: String { "Copy".getLocalizedResource() }

    var description: String { "CopyItemDescription".getLocalizedFormatResource(1) }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Copy") }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        home.rightClickedItem?.path?.hasPrefix("/") == true
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = home.rightClickedItem?.path else { return }
        try BaseTransferItemAction.copy([path])
    }
}
