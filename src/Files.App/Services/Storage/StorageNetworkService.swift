// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesStorage
import FilesShared
import Observation

@Observable
final class NetworkService: INetworkService {
    private(set) var mountedVolumes: [DriveItem] = []
    @ObservationIgnored private let watcher: MacOSDriveManager
    @ObservationIgnored private var subscription: AnyCancellable?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(watcher: MacOSDriveManager) {
        self.watcher = watcher
        subscription = watcher.deviceAdded.merge(with: watcher.deviceRemoved).sink { [weak self] _ in
            guard let self else { return }
            refresh?.cancel()
            refresh = Task { [weak self] in
                do { try await self?.updateMountedVolumesAsync() }
                catch is CancellationError { return }
                catch { FileLoggerProvider().createLogger("Network").warning("Could not refresh mounted network volumes") }
            }
        }
    }

    // macOS: Network Neighborhood discovery and shortcuts -> currently mounted nonlocal volumes.
    func getMountedVolumesAsync() async throws -> [DriveItem] {
        try await RemovableDrivesService.getMountedDrives(network: true)
    }

    func updateMountedVolumesAsync() async throws {
        watcher.start()
        generation += 1
        let request = generation
        let discovered = try await getMountedVolumesAsync()
        guard request == generation else { return }
        let existing = Dictionary(uniqueKeysWithValues: mountedVolumes.map { ($0.id, $0) })
        mountedVolumes = discovered.map { drive in
            guard let retained = existing[drive.id], retained.name == drive.name else { return drive }
            retained.updateFrom(drive)
            return retained
        }
        let retained = Set(mountedVolumes.map(ObjectIdentifier.init))
        for drive in existing.values where !retained.contains(ObjectIdentifier(drive)) {
            drive.stopWatchingSubfoldersAndDescendants()
        }
    }

    // macOS: WNetCancelConnection2 -> NSWorkspace unmount.
    func disconnectNetworkDrive(_ drive: DriveItem) throws {
        guard drive.isNetwork else { throw CocoaError(.featureUnsupported) }
        try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: drive.id, isDirectory: true))
    }
}
