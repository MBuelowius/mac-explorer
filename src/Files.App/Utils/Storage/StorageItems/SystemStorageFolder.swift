// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

// macOS: WinRT StorageFolder -> the filesystem-backed MacOSFolder.
struct SystemStorageFolder: BaseStorageFolder {
    let storageFolder: MacOSFolder
    var folder: MacOSFolder? { storageFolder }
    init(_ folder: MacOSFolder) { storageFolder = folder }

    static func fromPathAsync(_ path: String) async throws -> SystemStorageFolder {
        guard let folder = try await MacOSStorageService().getFolderAsync(path) as? MacOSFolder else {
            throw CocoaError(.fileReadUnknown)
        }
        return SystemStorageFolder(folder)
    }
}
