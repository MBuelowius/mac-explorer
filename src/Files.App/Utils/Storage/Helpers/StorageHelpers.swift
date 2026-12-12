// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

enum StorageHelpers {
    static func toStorageItem(_ path: String) async throws -> (any IStorageItem)? {
        let item = try await MacOSStorable.tryParse(URL(fileURLWithPath: path))
        if let file = item as? MacOSFile { return SystemStorageFile(file) }
        if let folder = item as? MacOSFolder { return SystemStorageFolder(folder) }
        return nil
    }

    static func fromPathAndType(_ customPath: String, _ itemType: FilesystemItemType?) -> any IStorageItemWithPath {
        if itemType == .file || itemType == .symlink { return StorageFileWithPath(nil, path: customPath) }
        return StorageFolderWithPath(nil, path: customPath)
    }

    static func getTypeFromPath(_ path: String) async throws -> FilesystemItemType {
        guard let item = try await toStorageItem(path) else { return .file }
        if item.attributes.isSymbolicLink { return .symlink }
        return item.isOfType(.folder) ? .directory : .file
    }

    // macOS: Win32 GetFileAttributes existence probe -> a filesystem URL resource lookup.
    static func exists(_ path: String) async throws -> Bool {
        try await MacOSStorable.tryParse(URL(fileURLWithPath: path)) != nil
    }
}

extension IStorageItem {
    func fromStorageItem(customPath: String? = nil) -> any IStorageItemWithPath {
        let storagePath = path.isEmpty ? customPath ?? "" : path
        if isOfType(.file) { return StorageFileWithPath(self as? any BaseStorageFile, path: storagePath) }
        return StorageFolderWithPath(self as? any BaseStorageFolder, path: storagePath)
    }
}
