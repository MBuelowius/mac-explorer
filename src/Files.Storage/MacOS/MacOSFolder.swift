// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Synchronization

public final class MacOSFolder: MacOSStorable, IMacOSFolder, IModifiableFolder, @unchecked Sendable {
    public func getItemsAsync(_ type: StorableType = .all) -> AsyncThrowingStream<any IStorableChild, Error> {
        let contents = DirectoryContents(url: url, type: type)
        return AsyncThrowingStream(unfolding: { try await contents.next() })
    }

    public func getStorablesAsync(_ type: StorableType = .all) -> AsyncThrowingStream<MacOSStorable, Error> {
        let contents = DirectoryContents(url: url, type: type)
        return AsyncThrowingStream(unfolding: { try await contents.next() })
    }

    @concurrent
    public func getFirstByNameAsync(_ name: String) async throws -> (any IStorableChild)? {
        try Task.checkCancellation()
        return try await MacOSStorable.tryParse(childURL(named: name))
    }

    @concurrent
    public func createFileAsync(_ desiredName: String, overwrite: Bool = false) async throws -> any IFile {
        try Task.checkCancellation()
        let child = try childURL(named: desiredName)
        if overwrite {
            try Data().write(to: child, options: .atomic)
        } else {
            try Data().write(to: child, options: .withoutOverwriting)
        }
        return try await MacOSStorageService().getFileAsync(child.path)
    }

    @concurrent
    public func createFolderAsync(_ desiredName: String, overwrite: Bool = false) async throws -> any IFolder {
        try Task.checkCancellation()
        let child = try childURL(named: desiredName)
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: child, withIntermediateDirectories: false)
        } catch let error as CocoaError where overwrite && error.code == .fileWriteFileExists {
            return try await MacOSStorageService().getFolderAsync(child.path)
        }
        return try await MacOSStorageService().getFolderAsync(child.path)
    }

    private func childURL(named name: String) throws -> URL {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return url.appending(component: name)
    }
}

private actor DirectoryContents {
    let url: URL
    let type: StorableType
    private nonisolated let enumerationError = Mutex<(any Error)?>(nil)
    private var enumerator: FileManager.DirectoryEnumerator?

    init(url: URL, type: StorableType) {
        self.url = url
        self.type = type
    }

    func next() throws -> MacOSStorable? {
        try Task.checkCancellation()
        // macOS: IShellFolder enumeration -> shallow FileManager enumeration with prefetched resource keys.
        if enumerator == nil {
            let folder = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard folder.isDirectory == true else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: url])
            }
            enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(MacOSStorable.resourceKeys),
                options: [.skipsSubdirectoryDescendants]
            ) { [weak self] _, error in
                self?.enumerationError.withLock { $0 = error }
                return false
            }
            guard enumerator != nil else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
            }
        }
        while let child = enumerator?.nextObject() as? URL {
            try Task.checkCancellation()
            let item: MacOSStorable
            do { item = try MacOSStorable.parse(child) }
            catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                continue
            }
            if item.attributes.isVolume, MacOSStorable.isAutomountPoint(item.id) { continue }
            switch type {
            case .all: return item
            case .file where item is MacOSFile: return item
            case .folder where item is MacOSFolder: return item
            default: continue
            }
        }
        try Task.checkCancellation()
        if let error = enumerationError.withLock({ $0 }) { throw error }
        return nil
    }
}
