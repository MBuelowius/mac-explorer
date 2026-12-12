// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

// macOS: Win32 file entries and shortcut attributes -> the prefetched MacOSFile snapshot.
struct NativeStorageFile: BaseStorageFile {
    let file: MacOSFile?
    init(_ file: MacOSFile) { self.file = file }

    var isShortcut: Bool { attributes.isAlias || attributes.isSymbolicLink }
}
