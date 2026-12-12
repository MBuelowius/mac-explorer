// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage

struct VirtualStorageFolder: BaseStorageFolder {
    let name: String
    var folder: MacOSFolder? { nil }
    var attributes: MacOSStorable.Attributes { .init(isDirectory: true) }
}
