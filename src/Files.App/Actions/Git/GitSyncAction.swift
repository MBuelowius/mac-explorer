// Copyright (c) Files Community
// Licensed under the MIT License.

struct GitSyncAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "GitSync".getLocalizedResource() }

    var description: String { "GitSyncDescription".getLocalizedResource() }

    var category: ActionCategory { .git }

    var glyph: RichGlyph { RichGlyph("\u{EDAB}") }

    var isExecutable: Bool {
        content.canExecuteGitAction
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(GitHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.shellPage?.gitRepositoryPath else { return }
        let service = try ioc.getCommandService(GitHelpers.self)
        try await service.syncOriginAsync(path, branch: content.shellPage?.gitBranchName)
    }
}
