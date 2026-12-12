// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import FilesStorage
import Foundation
import Observation

@MainActor
@Observable
class ExpandableSidebarItemBase: IExpandableSidebarFolder {
    var isExpandableFolder = false
    var hasUnrealizedChildren = false
    var isLeafWithChildren: Bool { isExpandableFolder }
    var isExpanded = false {
        didSet {
            if !isExpanded { stopWatchingSubfoldersAndDescendants() }
        }
    }

    private(set) var isLoaded = false
    var childItems = BulkConcurrentObservableCollection<any INavigationControlItem>()

    @ObservationIgnored private var watcher: MacOSFolderChangeWatcher?
    @ObservationIgnored private var subscription: AnyCancellable?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    // macOS: FileSystemWatcher child events -> vnode invalidation and a fresh directory snapshot.
    func loadSubfoldersAsync(
        _ path: String, showHidden: Bool, showDot: Bool
    ) async throws {
        guard isExpandableFolder else { return }
        generation += 1
        let request = generation
        let entries = try await FolderHelpers.enumerateSubfolders(path, showHidden: showHidden, showDot: showDot)
        guard request == generation else { return }

        let oldItems = Dictionary(childItems.items.compactMap { item in item.path.map { ($0, item) } },
                                  uniquingKeysWith: { first, _ in first })
        let retained = Set(entries.map(\.path))
        for (path, item) in oldItems where !retained.contains(path) {
            (item as? ExpandableSidebarItemBase)?.stopWatchingSubfoldersAndDescendants()
        }
        childItems.replaceAll(entries.map { entry in
            if let item = oldItems[entry.path] as? LocationItem {
                item.text = entry.name
                item.isHidden = entry.isHidden
                if !item.isLoaded { item.hasUnrealizedChildren = entry.hasSubfolders }
                return item
            }
            return LocationItem.createSubfolder(entry)
        })
        hasUnrealizedChildren = false
        isLoaded = true
    }

    func reloadSubfoldersAsync(_ path: String, showHidden: Bool, showDot: Bool) async throws {
        guard isExpanded, isExpandableFolder else { return }
        stopWatchingSubfolders()
        let watcher = MacOSFolderChangeWatcher(url: URL(fileURLWithPath: path, isDirectory: true))
        if (try? watcher.startWatcher()) != nil {
            self.watcher = watcher
            subscription = watcher.folderChanged.sink { [weak self] change in
                guard let self, self.isExpanded else { return }
                if !change.changeType.intersection([.delete, .rename, .revoke]).isEmpty {
                    self.stopWatchingSubfoldersAndDescendants()
                    self.childItems.clear()
                    self.isLoaded = false
                    return
                }
                self.reloadTask?.cancel()
                self.reloadTask = Task { [weak self] in
                    try? await self?.loadSubfoldersAsync(path, showHidden: showHidden, showDot: showDot)
                }
            }
        }
        try await loadSubfoldersAsync(path, showHidden: showHidden, showDot: showDot)
    }

    func stopWatchingSubfoldersAndDescendants() {
        stopWatchingSubfolders()
        for case let child as ExpandableSidebarItemBase in childItems.items {
            child.stopWatchingSubfoldersAndDescendants()
        }
    }

    private func stopWatchingSubfolders() {
        generation += 1
        reloadTask?.cancel()
        reloadTask = nil
        subscription = nil
        watcher?.stopWatcher()
        watcher = nil
    }
}
