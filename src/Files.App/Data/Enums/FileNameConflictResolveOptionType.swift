// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

enum FileNameConflictResolveOptionType: Int, Codable {
    case generateNewName = 0
    case replaceExisting = 1
    case skip = 2
    case none = 4
}
