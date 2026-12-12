// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage

struct TaggedItemModel: Sendable {
    let tagUids: [String]
    let storable: any IStorable
}
