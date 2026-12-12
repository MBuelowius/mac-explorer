// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct FolderAliasItem: Codable {
    let name: String
    let path: String

    private enum CodingKeys: String, CodingKey {
        case name = "Name"
        case path = "Path"
    }
}
