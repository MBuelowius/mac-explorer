// Copyright (c) Files Community
// Licensed under the MIT License.

// macOS: WinUI Stretch values -> Codable image scaling choices for AppKit.
enum Stretch: Int, Codable {
    case none
    case fill
    case uniform
    case uniformToFill
}
