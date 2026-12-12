// Copyright (c) Files Community
// Licensed under the MIT License.

struct GitPullAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "GitPull".getLocalizedResource() }

    var description: String { "GitPullDescription".getLocalizedResource() }

    var category: ActionCategory { .git }

    var glyph: RichGlyph { RichGlyph("\u{E74B}") }

    var isExecutable: Bool {
        content.canExecuteGitAction
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(GitHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.shellPage?.gitRepositoryPath else { return }
        let service = try ioc.getCommandService(GitHelpers.self)
        try await service.pullOriginAsync(path)
    }
}
