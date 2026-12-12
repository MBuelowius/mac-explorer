// Copyright (c) Files Community
// Licensed under the MIT License.

struct GitInitAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "InitRepo".getLocalizedResource() }

    var description: String { "InitRepoDescription".getLocalizedResource() }

    var category: ActionCategory { .git }

    var isExecutable: Bool {
        content.folder?.itemPath.map { $0 != "/" } == true && !content.isGitRepository
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(GitHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.folder?.itemPath else { return }
        let service = try ioc.getCommandService(GitHelpers.self)
        try await service.initializeRepositoryAsync(path)
    }
}
