// Copyright (c) Files Community
// Licensed under the MIT License.

struct GitPushAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Push".getLocalizedResource() }

    var description: String { "GitPushDescription".getLocalizedResource() }

    var category: ActionCategory { .git }

    var glyph: RichGlyph { RichGlyph("\u{E74A}") }

    var isExecutable: Bool {
        content.canExecuteGitAction
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(GitHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.shellPage?.gitRepositoryPath else { return }
        let service = try ioc.getCommandService(GitHelpers.self)
        try await service.pushToOriginAsync(path, branch: content.shellPage?.gitBranchName)
    }
}
