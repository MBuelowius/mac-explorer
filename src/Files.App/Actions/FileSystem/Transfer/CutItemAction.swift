// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct CutItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Cut".getLocalizedResource() }

    var description: String { "CutItemDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var accessKey: String { "X" }

    var automationId: String { "InnerNavigationToolbarCutButton" }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Cut") }

    var hotKey: HotKey { HotKey(.x, .ctrl) }

    var isExecutable: Bool {
        content.hasSelection
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(TransferHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(TransferHelpers.self)
        try await service.executeTransferAsync(content.selectedItems.map { try $0.getRequiredPath() }, in: page, move: true)
    }
}
