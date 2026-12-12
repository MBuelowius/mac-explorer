// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

enum SortOption: Int, Codable, Sendable {
    case name = 0
    case dateModified = 1
    case dateCreated = 2
    case size = 3
    case fileType = 4
    case syncStatus = 5
    case fileTag = 6
    case originalFolder = 7
    case dateDeleted = 8
    case path = 9
    case property = 10
}
