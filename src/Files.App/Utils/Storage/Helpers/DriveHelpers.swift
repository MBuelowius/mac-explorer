// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

enum DriveHelpers {
    // macOS: the Shell eject verb -> AppKit volume unmount and eject.
    @MainActor
    static func ejectDeviceAsync(_ path: String) throws {
        try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: path, isDirectory: true))
    }

    // macOS: drive letters and UNC paths -> the filesystem URL's volume and locality keys.
    @concurrent
    static func getRootFromPathAsync(_ devicePath: String) async throws -> StorageFolderWithPath? {
        try Task.checkCancellation()
        guard devicePath.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: devicePath)
        guard let root = try url.resourceValues(forKeys: [.volumeURLKey]).volume else { return nil }
        return StorageFolderWithPath(try await SystemStorageFolder.fromPathAsync(root.path))
    }

    @concurrent
    static func isNetworkStorageItemAsync(_ path: String) async throws -> Bool {
        try Task.checkCancellation()
        let url = URL(fileURLWithPath: path)
        return try url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == false
    }

    @MainActor
    static func getThumbnailAsync(_ folder: any BaseStorageFolder) async throws -> NSImage? {
        guard let url = folder.url else { return nil }
        return try await FileThumbnailHelper.getIconAsync(url.path)
    }
}
