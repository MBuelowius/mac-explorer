// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Darwin
import FilesStorage
import Foundation

final class StorageTrashBinService: IStorageTrashBinService {
    let watcher: any ITrashWatcher = MacOSTrashWatcher()
    let stateChanged = PassthroughSubject<Void, Never>()
    let trashURL: URL
    private let database: ServerSettingsDatabase
    private let serializer = DefaultJsonSettingsSerializer()
    private var subscription: AnyCancellable?
    private var refresh: Task<Void, Never>?
    private var containsItems = false

    private struct Origin: Codable, Sendable {
        let path: String
        let dateDeleted: Date
    }

    init(directory: URL) {
        trashURL = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash", directoryHint: .isDirectory)
        database = ServerSettingsDatabase(fileName: "trash.json", directory: directory)
        subscription = watcher.refreshRequested.sink { [weak self] _ in self?.queueRefresh() }
    }

    func startWatching() throws {
        queueRefresh()
        try Self.requireTrashDirectory(trashURL)
        try watcher.startWatcher()
    }

    func hasItems() -> Bool { containsItems }

    func isUnderTrashBin(_ path: String?) -> Bool {
        guard let path, path.hasPrefix("/"), !path.utf8.contains(0) else { return false }
        let root = trashURL.standardizedFileURL.path
        let candidate = URL(fileURLWithPath: path).standardizedFileURL.path
        return candidate == root || candidate.hasPrefix(root + "/")
    }

    func getAllRecycleBinFoldersAsync() async throws -> [URL] {
        try await Self.contents(of: trashURL)
    }

    func queryRecycleBinAsync() async throws -> (hasRecycleBin: Bool, numItems: Int, binSize: Int64) {
        let urls: [URL]
        do {
            urls = try await Self.contents(of: trashURL)
        } catch let error as POSIXError where error.code == .ENOENT {
            return (false, 0, 0)
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            return (false, 0, 0)
        }
        let size = urls.isEmpty ? 0 : try await CachedSizeProvider.sizeOfDirectory(at: trashURL, excludingNames: [".DS_Store"])
        return (true, urls.count, size)
    }

    func getSizeAsync() async throws -> Int64 { try await queryRecycleBinAsync().binSize }

    // macOS: TestRecycle -> filesystem eligibility for the current user's home-volume Trash.
    func canGoTrashBin(_ path: String?) async -> Bool {
        guard let path, path.hasPrefix("/"), !path.utf8.contains(0), !isUnderTrashBin(path) else { return false }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        return await Self.canMove(url, into: trashURL)
    }

    // macOS: SHFileOperation recycle and Windows original-path properties -> FileManager.trashItem and an app-owned origin index.
    func trashItemAsync(at url: URL) async throws -> URL {
        let url = url.standardizedFileURL
        try Task.checkCancellation()
        guard url.isFileURL, await canGoTrashBin(url.path), let identity = Self.identity(of: url) else {
            throw CocoaError(.fileWriteUnsupportedScheme, userInfo: [NSURLErrorKey: url])
        }
        try Task.checkCancellation()
        let origin = url.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: url.lastPathComponent).path
        try updateOrigins { $0[identity] = Origin(path: origin, dateDeleted: .now) }
        let trashed: URL
        do {
            trashed = try await Self.moveToTrash(url)
        } catch {
            try updateOrigins { $0.removeValue(forKey: identity) }
            throw error
        }
        try? watcher.startWatcher()
        queueRefresh()
        return trashed
    }

    func originalPath(for url: URL) -> String? { origin(for: url)?.path }
    func dateDeleted(for url: URL) -> Date? { origin(for: url)?.dateDeleted }

    // macOS: SHEmptyRecycleBin -> permanent removal of entries in the accessible home Trash.
    func emptyTrashBin() async throws {
        defer { queueRefresh() }
        for item in try await getAllRecycleBinFoldersAsync() {
            try Task.checkCancellation()
            guard let identity = Self.identity(of: item) else { continue }
            try await Self.delete(item, from: trashURL, identity: identity)
            try updateOrigins { $0.removeValue(forKey: identity) }
        }
    }

    // macOS: IFileOperation restore -> move a recorded item to its original path without replacing an existing entry.
    func restoreTrashAsync(at url: URL) async throws {
        guard isDirectTrashChild(url), let identity = Self.identity(of: url),
              let origin = origins[identity] else { throw CocoaError(.featureUnsupported) }
        try Task.checkCancellation()
        try await Self.restore(url, from: trashURL, to: URL(fileURLWithPath: origin.path), identity: identity)
        defer { queueRefresh() }
        try updateOrigins { $0.removeValue(forKey: identity) }
    }

    func restoreAllTrashesAsync() async throws -> (restored: Int, skipped: Int) {
        var restored = 0
        var skipped = 0
        for item in try await getAllRecycleBinFoldersAsync() {
            try Task.checkCancellation()
            if origin(for: item) == nil {
                skipped += 1
            } else {
                try await restoreTrashAsync(at: item)
                restored += 1
            }
        }
        return (restored, skipped)
    }

    private var origins: [String: Origin] {
        guard let value = database.exportSettings()["TrashOrigins"] else { return [:] }
        return (try? serializer.deserializeFromElement([String: Origin].self, value)) ?? [:]
    }

    private func origin(for url: URL) -> Origin? {
        guard isDirectTrashChild(url), let identity = Self.identity(of: url) else { return nil }
        return origins[identity]
    }

    private func isDirectTrashChild(_ url: URL) -> Bool {
        url.isFileURL && url.standardizedFileURL.deletingLastPathComponent().path == trashURL.standardizedFileURL.path
    }

    private func updateOrigins(_ change: (inout [String: Origin]) -> Void) throws {
        guard database.update({ settings in
            var origins = try settings["TrashOrigins"].map { try serializer.deserializeFromElement([String: Origin].self, $0) } ?? [:]
            change(&origins)
            settings["TrashOrigins"] = try serializer.serializeToElement(origins)
        }) else { throw CocoaError(.fileWriteUnknown) }
    }

    private func queueRefresh() {
        refresh?.cancel()
        let url = trashURL
        refresh = Task { [weak self] in
            let items = try? await Self.contents(of: url)
            guard !Task.isCancelled, let self else { return }
            if let items { containsItems = !items.isEmpty }
            stateChanged.send(())
        }
    }

    @concurrent
    private static func contents(of url: URL) async throws -> [URL] {
        try Task.checkCancellation()
        try requireTrashDirectory(url)
        let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        return items.filter { $0.lastPathComponent != ".DS_Store" }
    }

    @concurrent
    private static func canMove(_ url: URL, into trash: URL) async -> Bool {
        let resolvedParent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let source = resolvedParent.appending(path: url.lastPathComponent)
        let homeTrash = trash.resolvingSymlinksInPath()
        var trashEntry = stat()
        let trashExists = lstat(trash.path, &trashEntry) == 0
        guard trashExists ? trashEntry.st_mode & S_IFMT == S_IFDIR : errno == ENOENT else { return false }
        guard source.path != "/", source.path != homeTrash.path,
              !source.path.hasPrefix(homeTrash.path + "/"), !homeTrash.path.hasPrefix(source.path + "/"),
              FileManager.default.isWritableFile(atPath: resolvedParent.path) else { return false }
        var item = stat()
        var parent = stat()
        var home = stat()
        return lstat(source.path, &item) == 0 && stat(resolvedParent.path, &parent) == 0
            && stat(homeTrash.deletingLastPathComponent().path, &home) == 0
            && item.st_dev == parent.st_dev && item.st_dev == home.st_dev
    }

    private nonisolated static func identity(of url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let parent = url.deletingLastPathComponent()
        let volume = try? parent.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        return "\(volume ?? String(info.st_dev)):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
    }

    @concurrent
    private static func moveToTrash(_ url: URL) async throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
        return result as URL
    }

    private nonisolated static func requireTrashDirectory(_ trash: URL) throws {
        var info = stat()
        guard lstat(trash.path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey: trash])
        }
    }

    @concurrent
    private static func delete(_ item: URL, from trash: URL, identity: String) async throws {
        try requireTrashDirectory(trash)
        guard Self.identity(of: item) == identity else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.removeItem(at: item)
    }

    @concurrent
    private static func restore(_ item: URL, from trash: URL, to destination: URL, identity: String) async throws {
        try requireTrashDirectory(trash)
        guard Self.identity(of: item) == identity else { throw CocoaError(.fileNoSuchFile) }
        // Refuse a symlink anywhere in the destination's parent path, so a swapped shared folder can't redirect the restore.
        let parent = open(destination.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard parent >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(parent) }
        guard renameatx_np(AT_FDCWD, item.path, parent, destination.lastPathComponent, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }
}
