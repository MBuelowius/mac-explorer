// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
protocol INetworkService: Observable {
    var mountedVolumes: [DriveItem] { get }
    func getMountedVolumesAsync() async throws -> [DriveItem]
    func updateMountedVolumesAsync() async throws
    func disconnectNetworkDrive(_ drive: DriveItem) throws
}
