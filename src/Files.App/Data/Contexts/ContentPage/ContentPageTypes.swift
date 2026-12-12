// Copyright (c) Files Community
// Licensed under the MIT License.

enum ContentPageTypes: UInt16, Codable {
    case none
    case home
    case recycleBin
    case folder
    case zipFolder
    case ftp
    case library
    case cloudDrive
    case mtpDevice
    case searchResults
    case releaseNotes
    case settings
}
