// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

enum ArchiveSplittingSizes: Int, Codable {
    case none
    case mo10
    case mo100
    case mo1024
    case mo2048
    case mo5120
    case fat4092
    case cd650
    case cd700
    case dvd4480
    case dvd8128
    case bd23040
}
