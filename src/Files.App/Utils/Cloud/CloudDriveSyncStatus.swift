// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

enum CloudDriveSyncStatus: Int {
    case unknown = -1
    case folderOnline = 0
    case folderOfflinePartial = 1
    case folderOfflineFull = 2
    case folderOfflinePinned = 3
    case folderExcluded = 4
    case folderEmpty = 5
    case notSynced = 6
    case fileOnline = 8
    case fileSync = 9
    case fileOffline = 14
    case fileOfflinePinned = 15
    // macOS: iCloud reports conflicts and upload or download errors per item, so they get their own state.
    case syncError = 16

    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemIsDownloadingKey,
        .ubiquitousItemIsUploadingKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemHasUnresolvedConflictsKey,
        .ubiquitousItemDownloadingErrorKey, .ubiquitousItemUploadingErrorKey
    ]

    // macOS: Windows cloud filter placeholder states -> iCloud URL resource values.
    // ponytail: a folder reports its own state, not an aggregate of its children, so folderOfflinePartial never appears.
    init(_ values: URLResourceValues) {
        self.init(
            isUbiquitous: values.isUbiquitousItem == true, isFolder: values.isDirectory == true,
            downloadingStatus: values.ubiquitousItemDownloadingStatus,
            isTransferring: values.ubiquitousItemIsDownloading == true || values.ubiquitousItemIsUploading == true,
            isUploaded: values.ubiquitousItemIsUploaded != false,
            hasError: values.ubiquitousItemHasUnresolvedConflicts == true || values.ubiquitousItemDownloadingError != nil
                || values.ubiquitousItemUploadingError != nil
        )
    }

    init(isUbiquitous: Bool, isFolder: Bool, downloadingStatus: URLUbiquitousItemDownloadingStatus?,
         isTransferring: Bool, isUploaded: Bool, hasError: Bool) {
        if !isUbiquitous {
            self = .notSynced
        } else if hasError {
            self = .syncError
        } else if isTransferring || (!isFolder && !isUploaded) {
            self = .fileSync
        } else if downloadingStatus == .notDownloaded {
            self = isFolder ? .folderOnline : .fileOnline
        } else {
            self = isFolder ? .folderOfflineFull : .fileOffline
        }
    }

    init(path: String) {
        self = (try? URL(fileURLWithPath: path).resourceValues(forKeys: Self.resourceKeys)).map(Self.init) ?? .unknown
    }

    var isCloud: Bool { self != .notSynced && self != .unknown }

    // macOS: Finder offers Download Now for items not stored locally and Remove Download for local ones;
    // a folder can hold both kinds, so it offers both.
    func canDownload(isFolder: Bool) -> Bool { isCloud && (isFolder || self == .fileOnline) }
    func canRemoveDownload(isFolder: Bool) -> Bool { isCloud && (isFolder || self == .fileOffline || self == .fileOfflinePinned) }
}

struct CloudDriveSyncStatusUI {
    var syncStatus = CloudDriveSyncStatus.unknown

    // macOS: Segoe Fluent glyphs and themed icon styles -> the SF Symbols Finder shows for iCloud items.
    var glyph: String? {
        switch syncStatus {
        case .fileOnline, .folderOnline, .folderOfflinePartial: "icloud.and.arrow.down"
        case .fileOffline, .fileOfflinePinned, .folderOfflineFull, .folderOfflinePinned, .folderEmpty: "icloud"
        case .fileSync: "arrow.triangle.2.circlepath.icloud"
        case .folderExcluded: "icloud.slash"
        case .syncError: "exclamationmark.icloud"
        case .unknown, .notSynced: nil
        }
    }

    var syncStatusString: String {
        let key = switch syncStatus {
        case .fileOnline: "CloudDriveSyncStatus_Online"
        case .fileOffline, .fileOfflinePinned, .folderOfflineFull, .folderOfflinePinned, .folderEmpty: "CloudDriveSyncStatus_Offline"
        case .fileSync: "CloudDriveSyncStatus_Sync"
        case .folderOnline, .folderOfflinePartial: "CloudDriveSyncStatus_PartialOffline"
        case .folderExcluded: "CloudDriveSyncStatus_Excluded"
        case .syncError: "MacOS.CloudDriveSyncStatus_Error"
        case .unknown, .notSynced: "CloudDriveSyncStatus_Unknown"
        }
        return key.getLocalizedResource()
    }
}
