// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct CloudDriveSyncStatusTests {
    private func status(
        ubiquitous: Bool = true, folder: Bool = false, _ downloading: URLUbiquitousItemDownloadingStatus? = .current,
        transferring: Bool = false, uploaded: Bool = true, error: Bool = false
    ) -> CloudDriveSyncStatus {
        CloudDriveSyncStatus(isUbiquitous: ubiquitous, isFolder: folder, downloadingStatus: downloading,
                             isTransferring: transferring, isUploaded: uploaded, hasError: error)
    }

    @Test func mapsICloudResourceValues() {
        #expect(status(ubiquitous: false) == .notSynced)
        #expect(status(.notDownloaded) == .fileOnline)
        #expect(status(.current) == .fileOffline)
        #expect(status(.downloaded) == .fileOffline)
        #expect(status(.notDownloaded, transferring: true) == .fileSync)
        #expect(status(uploaded: false) == .fileSync)
        #expect(status(.notDownloaded, error: true) == .syncError)
        #expect(status(folder: true, .notDownloaded) == .folderOnline)
        #expect(status(folder: true, uploaded: false) == .folderOfflineFull)
        #expect(CloudDriveSyncStatusUI(syncStatus: .fileOnline).glyph == "icloud.and.arrow.down")
        #expect(CloudDriveSyncStatusUI(syncStatus: .notSynced).glyph == nil)
    }

    @Test func downloadMenuEntriesFollowStatus() {
        func item(_ status: CloudDriveSyncStatus, folder: Bool = false) -> ListedItem {
            let item = ListedItem()
            item.itemPath = "/scratch/\(status)"
            item.primaryItemAttribute = folder ? .folder : .file
            item.syncStatusUI.syncStatus = status
            return item
        }
        let online = item(.fileOnline), offline = item(.fileOffline), local = item(.notSynced), folder = item(.folderOfflineFull, folder: true)
        #expect(DownloadNowAction.urls([online, offline, local, folder]).map(\.lastPathComponent) == ["fileOnline", "folderOfflineFull"])
        #expect(RemoveDownloadAction.urls([online, offline, local, folder]).map(\.lastPathComponent) == ["fileOffline", "folderOfflineFull"])
        #expect(DownloadNowAction.urls([local, item(.fileSync), item(.syncError)]).isEmpty)
        #expect(RemoveDownloadAction.urls([local, item(.unknown, folder: true)]).isEmpty)
    }
}
