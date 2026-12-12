// Copyright (c) Files Community
// Licensed under the MIT License.

enum FilesystemItemType: Int, Codable, Sendable {
    case directory = 0
    case file = 1
    case symlink = 2
    case library = 3
}
