// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import Foundation

@MainActor
public final class MacOSTrashWatcher: ITrashWatcher {
    public let itemAdded = PassthroughSubject<TrashEvent, Never>()
    public let itemDeleted = PassthroughSubject<TrashEvent, Never>()
    public let itemChanged = PassthroughSubject<TrashEvent, Never>()
    public let itemRenamed = PassthroughSubject<TrashEvent, Never>()
    public let refreshRequested = PassthroughSubject<TrashEvent, Never>()

    private var watcher: MacOSFolderChangeWatcher?
    private var subscription: AnyCancellable?
    private var previous: [URL: Entry] = [:]
    private struct Entry: Equatable {
        let identity: FileIdentity.Identifier?
        let modified: Date?
        let size: Int?
    }

    public init() {}

    // macOS: per-user Windows Recycle Bin watcher -> user Trash directory and vnode-triggered snapshot comparisons.
    public func startWatcher() throws {
        guard watcher == nil else { return }
        let url = try FileManager.default.url(
            for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        let watcher = MacOSFolderChangeWatcher(url: url)
        try watcher.startWatcher()
        do {
            previous = try contents(at: url)
        } catch {
            watcher.stopWatcher()
            throw error
        }
        self.watcher = watcher
        subscription = watcher.folderChanged.sink { [weak self] change in
            guard let self else { return }
            if !change.changeType.intersection([.delete, .rename, .revoke]).isEmpty {
                self.stopWatcher()
                self.refreshRequested.send(.init(url: url, oldURL: nil))
            } else {
                self.refresh(at: url)
            }
        }
    }

    public func stopWatcher() {
        subscription = nil
        watcher?.stopWatcher()
        watcher = nil
        previous = [:]
    }

    private func contents(at directory: URL) throws -> [URL: Entry] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .volumeIdentifierKey, .fileResourceIdentifierKey]
        var result: [URL: Entry] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) {
            do {
                let values = try url.resourceValues(forKeys: keys)
                result[url] = Entry(identity: try FileIdentity.getFileFRN(url), modified: values.contentModificationDate, size: values.fileSize)
            } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                continue
            }
        }
        return result
    }

    private func refresh(at directory: URL) {
        guard let current = try? contents(at: directory) else {
            refreshRequested.send(.init(url: directory, oldURL: nil))
            return
        }
        let prior = previous
        previous = current
        var removed = Set(prior.keys).subtracting(current.keys)
        var added = Set(current.keys).subtracting(prior.keys)

        for url in removed.sorted(by: { $0.path < $1.path }) {
            guard let identity = prior[url]?.identity,
                  removed.filter({ prior[$0]?.identity == identity }).count == 1 else { continue }
            let matches = added.filter { current[$0]?.identity == identity }
            if matches.count == 1, let match = matches.first {
                removed.remove(url)
                added.remove(match)
                itemRenamed.send(.init(url: match, oldURL: url))
            }
        }
        for url in removed { itemDeleted.send(.init(url: url, oldURL: nil)) }
        for url in added { itemAdded.send(.init(url: url, oldURL: nil)) }
        for url in Set(current.keys).intersection(prior.keys) where current[url] != prior[url] {
            itemChanged.send(.init(url: url, oldURL: nil))
        }
        refreshRequested.send(.init(url: directory, oldURL: nil))
    }
}
