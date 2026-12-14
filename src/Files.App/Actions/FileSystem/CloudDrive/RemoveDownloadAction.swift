// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: upstream leaves OneDrive "Free up space" to the shell menu; iCloud's Remove Download is a command named after Finder.
struct RemoveDownloadAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "MacOS.RemoveDownload".getLocalizedResource() }

    var description: String { "MacOS.RemoveDownloadDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var isExecutable: Bool { !Self.urls(content.selectedItems).isEmpty }

    static func urls(_ items: [ListedItem]) -> [URL] {
        items.filter { $0.syncStatusUI.syncStatus.canRemoveDownload(isFolder: $0.isFolder) }
            .compactMap(\.itemPath).map { URL(fileURLWithPath: $0) }
    }

    func executeAsync(_ parameter: Any?) async throws {
        let urls = Self.urls(content.selectedItems)
        // Eviction coordinates with the sync daemon and can block, so it runs off the main actor.
        try await Task.detached { for url in urls { try FileManager.default.evictUbiquitousItem(at: url) } }.value
    }
}
