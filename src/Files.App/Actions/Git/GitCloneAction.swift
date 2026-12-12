// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct GitCloneAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Clone".getLocalizedResource() }

    var description: String { "GitCloneDescription".getLocalizedResource() }

    var category: ActionCategory { .git }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Git") }

    var isExecutable: Bool {
        content.canCreateItem && !content.isGitRepository
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IDialogService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(IDialogService.self)
        try await service.showCloneRepoDialog(parameter.map { String(describing: $0) } ?? "", in: page)
    }
}
