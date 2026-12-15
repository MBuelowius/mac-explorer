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

    var isServiceAvailable: Bool { ioc.isServiceRegistered(GitHelpers.self) }

    // macOS: IDialogService has no implementation yet, so the action shows the clone dialog itself.
    func executeAsync(_ parameter: Any?) async throws {
        guard let directory = content.shellPage?.workingDirectory else { return }
        let service = try ioc.getCommandService(GitHelpers.self)
        let viewModel = CloneRepoDialogViewModel(parameter.map { String(describing: $0) } ?? "", directory, service: service)
        await CloneRepoDialog(viewModel).showAsync()
    }
}
