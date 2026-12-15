// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesStorage

@MainActor
final class ShelfViewModel {
    private struct WatcherReference {
        let folderWatcher: MacOSFolderChangeWatcher
        let changes: AnyCancellable
        var referenceCount: Int
    }

    let changed = PassthroughSubject<Void, Never>()
    private(set) var items: [ShelfItem] = [] { didSet { changed.send() } }
    private var watchers: [String: WatcherReference] = [:]

    // macOS: upstream's storage service and IImageService -> the path itself, its display name and NSWorkspace's icon.
    func addItems(_ paths: [String]) {
        for path in paths where !items.contains(where: { $0.path == path }) && FileManager.default.fileExists(atPath: path) {
            items.append(ShelfItem(path: path, name: FileManager.default.displayName(atPath: path),
                                   icon: NSWorkspace.shared.icon(forFile: path)))
            watch((path as NSString).deletingLastPathComponent)
        }
    }

    func removeItem(_ item: ShelfItem) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        unwatch((item.path as NSString).deletingLastPathComponent)
    }

    func clearItems() {
        for item in items { removeItem(item) }
    }

    // One watcher per parent folder, shared by every shelf item in it, removes items deleted or moved away elsewhere.
    private func watch(_ parentPath: String) {
        if watchers[parentPath] != nil {
            watchers[parentPath]?.referenceCount += 1
            return
        }
        let watcher = MacOSFolderChangeWatcher(url: URL(fileURLWithPath: parentPath, isDirectory: true))
        guard (try? watcher.startWatcher()) != nil else { return }
        let changes = watcher.folderChanged.sink { [weak self] _ in self?.watcherCollectionChanged(parentPath) }
        watchers[parentPath] = WatcherReference(folderWatcher: watcher, changes: changes, referenceCount: 1)
    }

    private func unwatch(_ parentPath: String) {
        guard var reference = watchers[parentPath] else { return }
        reference.referenceCount -= 1
        if reference.referenceCount < 1 {
            reference.folderWatcher.stopWatcher()
            watchers[parentPath] = nil
        } else {
            watchers[parentPath] = reference
        }
    }

    private func watcherCollectionChanged(_ parentPath: String) {
        for item in items where (item.path as NSString).deletingLastPathComponent == parentPath
            && !FileManager.default.fileExists(atPath: item.path) {
            removeItem(item)
        }
    }
}
