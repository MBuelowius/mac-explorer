// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct CopyItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Copy".getLocalizedResource() }

    var description: String { "CopyItemDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var accessKey: String { "C" }

    var automationId: String { "InnerNavigationToolbarCopyButton" }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Copy") }

    var hotKey: HotKey { HotKey(.c, .ctrl) }

    var isExecutable: Bool {
        content.hasSelection
    }

    func executeAsync(_ parameter: Any?) async throws {
        try BaseTransferItemAction.copy(content.selectedItems.map { try $0.getRequiredPath() })
    }
}
