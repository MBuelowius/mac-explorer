// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesStorage
import Observation

enum DriveType: Int, Sendable {
    case fixed = 0, removable, network, ram, cdRom, floppyDisk, unknown, noRootDirectory, virtualDrive, cloudDrive

    var resourceKey: String {
        switch self {
        case .fixed: "DriveTypeFixed"
        case .removable: "DriveTypeRemovable"
        case .network: "DriveTypeNetwork"
        case .ram: "DriveTypeRam"
        case .cdRom: "DriveTypeCDRom"
        case .floppyDisk: "DriveTypeFloppyDisk"
        case .unknown: "DriveTypeUnknown"
        case .noRootDirectory: "DriveTypeNoRootDirectory"
        case .virtualDrive: "DriveTypeVirtualDrive"
        case .cloudDrive: "DriveTypeCloudDrive"
        }
    }
}

@MainActor
@Observable
final class DriveItem: ExpandableSidebarItemBase, INavigationControlItem, IFolder {
    var icon: NSImage?
    var iconData: Data?
    nonisolated let root: SystemStorageFolder
    let path: String?
    nonisolated let id: String
    nonisolated let name: String
    private(set) var deviceID: String?
    let itemType: NavigationControlItemType = .drive
    private(set) var type: DriveType = .unknown
    private(set) var maxSpace: Int64 = 0
    private(set) var freeSpace: Int64 = 0
    private(set) var filesystem = ""
    override var expansionPath: String? { path }
    var text: String { name }
    var section: SectionType { isNetwork ? .network : .drives }
    var isPinned: Bool { Ioc.default.getService(IQuickAccessService.self)?.isItemPinned(id) == true }
    var isRemovable: Bool { type == .removable || type == .cdRom }
    var isNetwork: Bool { type == .network }
    var maxSpaceText: String { ByteCountFormatter.string(fromByteCount: maxSpace, countStyle: .file) }
    var freeSpaceText: String { ByteCountFormatter.string(fromByteCount: freeSpace, countStyle: .file) }
    var usedSpaceText: String { ByteCountFormatter.string(fromByteCount: spaceUsed, countStyle: .file) }
    var spaceUsed: Int64 { max(0, maxSpace - freeSpace) }
    var showDriveDetails: Bool { maxSpace > 0 }
    var percentageUsed: Double { maxSpace > 0 ? 100 * Double(spaceUsed) / Double(maxSpace) : 0 }
    var typeText: String { type.resourceKey.getLocalizedResource() }
    var spaceText: String? {
        guard showDriveDetails else { return nil }
        return "DriveFreeSpaceAndCapacity".getLocalizedResource()
            .replacingOccurrences(of: "{0}", with: freeSpaceText)
            .replacingOccurrences(of: "{1}", with: maxSpaceText)
    }
    var toolTip: String? { isNetwork ? nil : spaceText }
    var iconElement: NSImage? { icon }
    var menuOptions: ContextMenuOptions? {
        ContextMenuOptions(isLocationItem: true, showProperties: true, showEjectDevice: isRemovable)
    }
    var children: BulkConcurrentObservableCollection<any INavigationControlItem>? { isExpandableFolder ? childItems : nil }

    private init(root: SystemStorageFolder, name: String) {
        self.root = root
        self.path = root.path
        self.id = root.path
        self.name = name
        super.init()
        isExpandableFolder = true
        hasUnrealizedChildren = true
    }

    static func createFromPropertiesAsync(_ url: URL) async throws -> DriveItem {
        let root = try await SystemStorageFolder.fromPathAsync(url.path)
        let values = try await volumeProperties(url)
        let drive = DriveItem(root: root, name: values.name ?? root.displayName)
        drive.apply(values)
        return drive
    }

    func updatePropertiesAsync() async throws {
        apply(try await Self.volumeProperties(URL(fileURLWithPath: id, isDirectory: true)))
    }

    func updateFrom(_ updated: DriveItem) {
        deviceID = updated.deviceID
        type = updated.type
        filesystem = updated.filesystem
        maxSpace = updated.maxSpace
        freeSpace = updated.freeSpace
    }

    func loadThumbnailAsync() async throws {
        icon = try await FileThumbnailHelper.getIconAsync(id)
    }

    nonisolated func getItemsAsync(_ type: StorableType) -> AsyncThrowingStream<any IStorableChild, Error> {
        root.storageFolder.getItemsAsync(type)
    }

    func compareTo(_ other: any INavigationControlItem) -> ComparisonResult {
        if let drive = other as? DriveItem, drive.type != type {
            return type.rawValue < drive.type.rawValue ? .orderedAscending : .orderedDescending
        }
        return text.localizedStandardCompare(other.text)
    }

    private struct VolumeProperties: Sendable {
        let name: String?
        let deviceID: String?
        let type: DriveType
        let capacity: Int64
        let free: Int64
        let filesystem: String
    }

    // macOS: Windows drive types, labels and size queries -> localized volume, mount type and capacity resource keys.
    @concurrent
    private static func volumeProperties(_ url: URL) async throws -> VolumeProperties {
        try Task.checkCancellation()
        let values = try url.resourceValues(forKeys: [
            .volumeLocalizedNameKey, .volumeNameKey, .volumeUUIDStringKey, .volumeIsLocalKey,
            .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey, .volumeLocalizedFormatDescriptionKey
        ])
        try Task.checkCancellation()
        let type: DriveType
        if values.volumeIsLocal == false {
            type = .network
        } else if values.volumeIsRemovable == true || values.volumeIsEjectable == true {
            type = .removable
        } else {
            type = values.volumeIsLocal == true ? .fixed : .unknown
        }
        return VolumeProperties(
            name: values.volumeLocalizedName ?? values.volumeName, deviceID: values.volumeUUIDString,
            type: type, capacity: Int64(values.volumeTotalCapacity ?? 0),
            free: Int64(values.volumeAvailableCapacity ?? 0), filesystem: values.volumeLocalizedFormatDescription ?? ""
        )
    }

    private func apply(_ values: VolumeProperties) {
        deviceID = values.deviceID
        type = values.type
        filesystem = values.filesystem
        maxSpace = max(0, values.capacity)
        freeSpace = min(maxSpace, max(0, values.free))
    }
}
