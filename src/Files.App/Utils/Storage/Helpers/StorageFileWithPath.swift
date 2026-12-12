// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct StorageFileWithPath: IStorageItemWithPath {
    let path: String
    let file: (any BaseStorageFile)?
    var item: (any IStorageItem)? { file }
    var name: String { file?.name ?? (path as NSString).lastPathComponent }
    var itemType: FilesystemItemType { .file }

    init(_ file: (any BaseStorageFile)?, path: String) {
        self.file = file
        self.path = path
    }

    init(_ file: any BaseStorageFile) {
        self.init(file, path: file.path)
    }
}
