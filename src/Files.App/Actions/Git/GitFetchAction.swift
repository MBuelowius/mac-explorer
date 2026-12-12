// Copyright (c) Files Community
// Licensed under the MIT License.

struct GitFetchAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "GitFetch".getLocalizedResource() }

    var description: String { "GitFetchDescription".getLocalizedResource() }

    var category: ActionCategory { .git }

    var isExecutable: Bool {
        content.canExecuteGitAction
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(GitHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.shellPage?.gitRepositoryPath else { return }
        let service = try ioc.getCommandService(GitHelpers.self)
        try await service.fetchOriginAsync(path, reportProgress: true)
    }
}
