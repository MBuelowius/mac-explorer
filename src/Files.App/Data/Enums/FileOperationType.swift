// Copyright (c) Files Community
// Licensed under the MIT License.

enum FileOperationType: Int, Codable, Sendable {
    case createNew = 0
    case rename = 1
    case copy = 3
    case move = 4
    case extract = 5
    case recycle = 6
    case restore = 7
    case delete = 8
    case createLink = 9
    case prepare = 10
    case compressed = 11
    case git = 12
    case installFont = 13
}
