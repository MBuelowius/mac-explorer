// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

// macOS: Win32 FindFirstFileEx and FindNextFile -> cancellable FileManager enumeration with prefetched URL resource values.
@MainActor
enum MacOSStorageEnumerator {
    static func listEntries(
        _ path: String, showHidden: Bool? = nil, showDotFiles: Bool? = nil, countLimit: Int = -1,
        intermediateAction: (([ListedItem]) async -> Void)? = nil
    ) async throws -> [ListedItem] {
        let root = try await SystemStorageFolder.fromPathAsync(path)
        return try await UniversalStorageEnumerator.listEntries(
            root, showHidden: showHidden, showDotFiles: showDotFiles, countLimit: countLimit,
            intermediateAction: intermediateAction
        )
    }

    static func getFolder(_ item: MacOSFolder) -> ListedItem {
        UniversalStorageEnumerator.addFolderAsync(SystemStorageFolder(item))
    }

    static func getFile(_ item: MacOSFile) -> ListedItem {
        UniversalStorageEnumerator.addFileAsync(NativeStorageFile(item))
    }
}
