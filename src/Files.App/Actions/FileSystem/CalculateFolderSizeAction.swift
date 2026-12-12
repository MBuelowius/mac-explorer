// Copyright (c) Files Community
// Licensed under the MIT License.

struct CalculateFolderSizeAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "CalculateFolderSize".getLocalizedResource() }

    var description: String { "CalculateFolderSizeDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var isExecutable: Bool {
        [.folder, .library, .cloudDrive, .recycleBin, .searchResults].contains(content.pageType)
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let directory = page.workingDirectory
        let folders = page.listedItems.filter { $0.isFolder && !$0.isArchive && !$0.isShortcut }
        let sizeProvider = ioc.getRequiredService(ISizeProvider.self)
        for folder in folders {
            try Task.checkCancellation()
            guard page.workingDirectory == directory else { return }
            try await folder.calculateSize(using: sizeProvider)
        }
    }
}
