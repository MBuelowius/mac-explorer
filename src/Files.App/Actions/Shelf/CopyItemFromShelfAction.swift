// Copyright (c) Files Community
// Licensed under the MIT License.

struct CopyItemFromShelfAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var shelf: any IShelfContext { ioc.getRequiredService(IShelfContext.self) }

    var label: String { "Copy".getLocalizedResource() }

    var description: String { "CopyItemDescription".getLocalizedFormatResource(shelf.selectedItems.count) }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Copy") }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        shelf.hasSelection && content.shellPage != nil
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(TransferHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(TransferHelpers.self)
        try await service.executeTransferAsync(shelf.selectedItems.map(\.path), in: page, move: false)
    }
}
