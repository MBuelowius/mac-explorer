// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

@MainActor
final class RemovableDrivesService: IRemovableDrivesService {
    func createWatcher() -> MacOSDriveManager { .default }

    // macOS: the Windows system drive letter and drive discovery server -> root and local mount URLs.
    func getPrimaryDriveAsync() async throws -> any IFolder {
        try await MacOSStorageService().getFolderAsync("/")
    }

    func getDrivesAsync() async throws -> [DriveItem] {
        try await Self.getMountedDrives(network: false)
    }

    func updateDrivePropertiesAsync(_ drive: DriveItem) async throws {
        try await drive.updatePropertiesAsync()
    }

    static func getMountedDrives(network: Bool) async throws -> [DriveItem] {
        let urls = try await MacOSDriveManager.mountedVolumeURLs(network: network)
        return try await withThrowingTaskGroup(of: DriveItem?.self) { group in
            for url in urls {
                group.addTask { try? await DriveItem.createFromPropertiesAsync(url) }
            }
            var drives: [DriveItem] = []
            for try await drive in group {
                if let drive { drives.append(drive) }
            }
            try Task.checkCancellation()
            return drives.sorted {
                let left = network ? $0.name : $0.id
                let right = network ? $1.name : $1.id
                return left.localizedStandardCompare(right) == .orderedAscending
            }
        }
    }
}
