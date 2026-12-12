// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

// macOS: WinRT StorageFile -> the filesystem-backed MacOSFile.
struct SystemStorageFile: BaseStorageFile {
    let file: MacOSFile?
    init(_ file: MacOSFile) { self.file = file }

    static func fromPathAsync(_ path: String) async throws -> SystemStorageFile? {
        guard let file = try await MacOSStorageService().tryGetFileAsync(path) as? MacOSFile else { return nil }
        return SystemStorageFile(file)
    }
}
