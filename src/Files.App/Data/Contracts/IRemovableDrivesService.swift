// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage

@MainActor
protocol IRemovableDrivesService {
    func getPrimaryDriveAsync() async throws -> any IFolder
    func createWatcher() -> MacOSDriveManager
    func getDrivesAsync() async throws -> [DriveItem]
    func updateDrivePropertiesAsync(_ drive: DriveItem) async throws
}
