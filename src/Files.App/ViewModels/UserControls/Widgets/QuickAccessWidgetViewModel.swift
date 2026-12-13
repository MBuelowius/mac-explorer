// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

final class QuickAccessWidgetViewModel: BaseWidgetViewModel {
    private var subscription: AnyCancellable?
    private(set) var items: [WidgetFolderCardItem] = []

    override init(shell: BaseShellPage) {
        super.init(shell: shell)
        subscription = quickAccess.pinnedFoldersChanged.sink { [weak self] in self?.replaceItems($0) }
        replaceItems(quickAccess.pinnedFolders)
    }

    override func refreshWidgetAsync() async {
        replaceItems(await quickAccess.getPinnedFoldersAsync())
    }

    private func replaceItems(_ paths: [String]) {
        let current = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.path.map { ($0, item) } })
        items = paths.map { current[$0] ?? WidgetFolderCardItem(path: $0, isPinned: true) }
        changed.send()
    }
}
