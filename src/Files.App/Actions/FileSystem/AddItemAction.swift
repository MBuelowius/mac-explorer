// Copyright (c) Files Community
// Licensed under the MIT License.

struct AddItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "BaseLayoutContextFlyoutNew_Label".getLocalizedResource() }

    var description: String { "AddItemDescription".getLocalizedResource() }

    var extendedLabel: String { description }

    var category: ActionCategory { .create }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.New.Item") }

    var hotKey: HotKey { HotKey(.i, .ctrlShift) }

    var isExecutable: Bool {
        content.canCreateItem
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IDialogService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(IDialogService.self)
        try await service.showAddItemDialog(page)
    }
}
