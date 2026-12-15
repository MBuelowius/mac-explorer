// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

// macOS: ObservableObject with paired Visibility properties -> an @Observable model. A date or drive value that is
// nil keeps its row hidden, where upstream set the paired Visibility property in each setter.
@MainActor
@Observable
final class SelectedItemsPropertiesViewModel {
    var loadCombinedItemsGlyph = false
    var iconData: NSImage?

    var itemName: String?
    var originalItemName: String?
    var itemType: String?
    var driveFileSystem: String?
    var itemLocation: String?

    var itemSize: String?
    var itemSizeOnDisk: String?
    var uncompressedItemSize: String?
    var itemSizeVisibility = false
    var isUncompressedItemSizeVisibile = false
    var itemSizeBytes: Int64 = 0
    var itemSizeOnDiskBytes: Int64 = 0
    var itemSizeProgressVisibility = false
    var itemSizeOnDiskProgressVisibility = false

    var locationsCount = 0
    var foldersCount = 0
    var filesCount = 0
    var filesAndFoldersCountString: String?
    var filesAndFoldersCountVisibility = false

    var driveUsedSpaceValue: Int64?
    var driveFreeSpaceValue: Int64?
    var driveCapacityValue: Int64?
    var driveUsedSpace: String? { driveUsedSpaceValue.map(Self.toSizeString) }
    var driveUsedSpaceLongSize: String? { driveUsedSpaceValue.map(Self.toLongSizeString) }
    var driveFreeSpace: String? { driveFreeSpaceValue.map(Self.toSizeString) }
    var driveFreeSpaceLongSize: String? { driveFreeSpaceValue.map(Self.toLongSizeString) }
    var driveCapacity: String? { driveCapacityValue.map(Self.toSizeString) }
    var driveCapacityLongSize: String? { driveCapacityValue.map(Self.toLongSizeString) }
    var drivePercentageValue: Double {
        guard let capacity = driveCapacityValue, capacity > 0 else { return 0 }
        return Double(driveUsedSpaceValue ?? 0) / Double(capacity) * 100
    }

    var itemCreatedTimestampReal: Date?
    var itemModifiedTimestampReal: Date?
    var itemAccessedTimestampReal: Date?
    // Read by GeneralPage's one-second timer, so relative date formats stay current while the window is open.
    var itemCreatedTimestamp: String? { itemCreatedTimestampReal.map(dateTimeFormatter.toShortLabel) }
    var itemModifiedTimestamp: String? { itemModifiedTimestampReal.map(dateTimeFormatter.toShortLabel) }
    var itemAccessedTimestamp: String? { itemAccessedTimestampReal.map(dateTimeFormatter.toShortLabel) }
    var lastSeparatorVisibility = true

    var cleanupVisibility = false
    var formatVisibility = false
    var itemAttributesVisibility = true

    var shortcutItemType: String?
    var shortcutItemPath: String?
    var shortcutItemPathEditedValue: String?
    var isShortcutItemPathReadOnly = false

    var propertySections: [FilePropertySection] = []
    var isPropertiesLoaded = false

    // The checkboxes edit the EditedValue copies; Save writes them back to the item, as upstream does.
    var isReadOnly: Bool?
    var isReadOnlyEditedValue: Bool?
    var isHidden: Bool?
    var isHiddenEditedValue: Bool?
    // macOS: the Finder "Locked" flag (UF_IMMUTABLE); Windows has no counterpart attribute.
    var isLocked: Bool?
    var isLockedEditedValue: Bool?
    // macOS: shows APFS/HFS+ transparent compression (UF_COMPRESSED). No public API sets it, so it is read-only (#21).
    var isContentCompressed: Bool?

    // macOS: the Zone.Identifier stream -> the com.apple.quarantine extended attribute Gatekeeper reads.
    var isDownloadedFile = false
    var isUnblockFileSelected = false

    // macOS: Windows' "Opens with" row of the classic dialog, kept here because Launch Services lets each file
    // choose its default application.
    var opensWithApplication: URL?
    var opensWithApplicationEditedValue: URL?

    private let dateTimeFormatter = Ioc.default.getRequiredService(IDateTimeFormatter.self)

    nonisolated static func toSizeString(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    nonisolated static func toLongSizeString(_ size: Int64) -> String {
        "\(toSizeString(size)) (\(size.formatted()) \("ItemSizeBytes".getLocalizedResource()))"
    }
}
