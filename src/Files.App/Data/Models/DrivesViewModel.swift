// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import FilesShared
import FilesStorage
import Observation

@MainActor
@Observable
final class DrivesViewModel {
    private(set) var drives: [DriveItem] = []
    private let removableDrivesService: any IRemovableDrivesService
    private let folderSizeProvider: any ISizeProvider
    @ObservationIgnored private let watcher: MacOSDriveManager
    @ObservationIgnored private var subscription: AnyCancellable?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(removableDrivesService: any IRemovableDrivesService, folderSizeProvider: any ISizeProvider) {
        self.removableDrivesService = removableDrivesService
        self.folderSizeProvider = folderSizeProvider
        watcher = removableDrivesService.createWatcher()
        subscription = watcher.deviceAdded.merge(with: watcher.deviceRemoved).sink { [weak self] _ in
            guard let self else { return }
            refresh?.cancel()
            refresh = Task { [weak self] in
                do { try await self?.updateDrivesAsync() }
                catch is CancellationError { return }
                catch { FileLoggerProvider().createLogger("Drives").warning("Could not refresh mounted drives") }
            }
        }
    }

    func updateDrivesAsync() async throws {
        watcher.start()
        generation += 1
        let request = generation
        let discovered = try await removableDrivesService.getDrivesAsync()
        guard request == generation else { return }
        var existing = Dictionary(uniqueKeysWithValues: drives.map { ($0.id, $0) })
        drives = discovered.map { drive in
            guard let retained = existing[drive.id], retained.name == drive.name else { return drive }
            existing.removeValue(forKey: drive.id)
            retained.updateFrom(drive)
            return retained
        }
        for drive in existing.values { drive.stopWatchingSubfoldersAndDescendants() }
        if !existing.isEmpty { try await folderSizeProvider.cleanAsync() }
    }
}
