// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: upstream leaves OneDrive pinning to the shell menu; iCloud's Download Now is a command named after Finder.
struct DownloadNowAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "MacOS.DownloadNow".getLocalizedResource() }

    var description: String { "MacOS.DownloadNowDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var isExecutable: Bool { !Self.urls(content.selectedItems).isEmpty }

    static func urls(_ items: [ListedItem]) -> [URL] {
        items.filter { $0.syncStatusUI.syncStatus.canDownload(isFolder: $0.isFolder) }
            .compactMap(\.itemPath).map { URL(fileURLWithPath: $0) }
    }

    func executeAsync(_ parameter: Any?) async throws {
        for url in Self.urls(content.selectedItems) { try FileManager.default.startDownloadingUbiquitousItem(at: url) }
    }
}
