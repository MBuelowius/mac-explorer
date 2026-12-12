// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

enum GroupOption: Int, Codable {
    case none = 0
    case name = 1
    case dateModified = 2
    case dateCreated = 3
    case size = 4
    case fileType = 5
    case syncStatus = 6
    case fileTag = 7
    case originalFolder = 8
    case dateDeleted = 9
    case folderPath = 10
    case property = 11
}
