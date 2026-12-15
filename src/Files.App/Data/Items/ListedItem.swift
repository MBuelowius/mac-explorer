// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesStorage
import FilesShared
import Observation

@MainActor
@Observable
class ListedItem: IListedItem, IGroupableItem {
    var isHiddenItem = false
    var isPackage = false
    var isAlias = false
    var isSymbolicLink = false
    var isDriveRoot = false
    var primaryItemAttribute: StorageItemTypes = .file
    var preloadedIconData: Data?
    var needsDelayedThumbnailLoad = false
    var folderRelativeId: String?
    var containsFilesOrFolders = true
    var loadFileIcon = false
    var loadCustomIcon = false
    var customIcon: NSImage? {
        didSet { loadCustomIcon = customIcon != nil }
    }
    var customIconSource: URL?
    var fileImage: NSImage?
    var iconOverlay: NSImage?
    var fileTags: [String] = []
    var fileDetails: [FileProperty]?
    var syncStatusUI = CloudDriveSyncStatusUI()
    var opacity = 1.0
    var itemPath: String?
    var itemNameRaw: String?
    var itemType: String?
    var fileExtension: String?
    var isCalculatingSize = false
    var fileSizeBytes: Int64 = 0
    var isSizeKnown = false
    var itemDateModifiedReal: Date?
    var itemDateCreatedReal: Date?
    var itemDateAccessedReal: Date?
    var imageDimensions: String?
    var fileVersion: String?
    var mediaDuration: String?
    var contextualProperty: String?
    var itemPropertiesInitialized = false
    var showDriveStorageDetails = false
    var maxSpace: Int64 = 0
    var spaceUsed: Int64 = 0
    var key: String?
    var archiveEntry: (location: ZipStorageFolder, entry: ZipStorageFolder.Entry)?
    var itemFile: (any BaseStorageFile)?

    init(folderRelativeId: String? = nil) {
        self.folderRelativeId = folderRelativeId
    }

    var name: String? {
        guard let itemNameRaw, !isFolder,
              Ioc.default.getService(IFoldersSettingsService.self)?.showFileExtensions == false else { return itemNameRaw }
        let withoutExtension = (itemNameRaw as NSString).deletingPathExtension
        return withoutExtension.isEmpty ? itemNameRaw : withoutExtension
    }

    var isPinned: Bool {
        guard let itemPath else { return false }
        return Ioc.default.getService(IQuickAccessService.self)?.isItemPinned(itemPath) == true
    }

    // macOS: fileTags holds Finder tag entries, resolved by name instead of by UID.
    var fileTagsUI: [TagViewModel]? {
        guard !fileTags.isEmpty else { return nil }
        return FileTagsHelper.tagViewModels(fileTags, definitions: Ioc.default.getService(IFileTagsSettingsService.self)?.fileTagList ?? [])
    }

    private static let defaultDateFormatter = SystemDateTimeFormatter()
    var dateTimeFormatter: any IDateTimeFormatter {
        Ioc.default.getService(IDateTimeFormatter.self) ?? Self.defaultDateFormatter
    }

    // macOS: WinRT date and byte-size labels -> the user date formatter and ByteCountFormatter.
    var itemDateModified: String? { itemDateModifiedReal.map(dateTimeFormatter.toShortLabel) }
    var itemDateCreated: String? { itemDateCreatedReal.map(dateTimeFormatter.toShortLabel) }
    var itemDateAccessed: String? { itemDateAccessedReal.map(dateTimeFormatter.toShortLabel) }
    var fileSize: String? {
        guard isSizeKnown else { return nil }
        let format = Ioc.default.getService(IFoldersSettingsService.self)?.sizeUnitFormat ?? .binaryUnits
        return ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: format == .binaryUnits ? .binary : .decimal)
    }
    var fileSizeDisplay: String { fileSize ?? "ItemSizeNotCalculated".getLocalizedResource() }
    var showViewSizeButton: Bool { isFolder && !isSizeKnown && !isCalculatingSize }
    var showCalculatingText: Bool { isCalculatingSize }
    var sizeText: String? { showCalculatingText ? "Calculating".getLocalizedResource() : fileSize }
    var itemTooltipText: String { [name, itemType, fileSize, itemDateModified].compactMap { $0 }.joined(separator: "\n") }
    var hasTags: Bool { !fileTags.isEmpty }

    var isFolder: Bool { primaryItemAttribute == .folder }
    var isArchive: Bool { FileExtensionHelpers.isZipFile(fileExtension ?? itemPath) }
    var isScriptFile: Bool { FileExtensionHelpers.isScriptFile(fileExtension ?? itemPath) }
    var isRecycleBinItem: Bool { self is RecycleBinItem }
    var isShortcut: Bool { self is any IShortcutItem }
    var isLinkItem: Bool { (self as? any IShortcutItem)?.isUrl == true }
    var isGitItem: Bool { self is any IGitItem }
    var asRecycleBinItem: RecycleBinItem? { self as? RecycleBinItem }
    var asGitItem: GitItem? { self as? GitItem }

    // macOS: Windows executable extensions -> filesystem executable permissions.
    var isExecutable: Bool {
        guard !isFolder, let itemPath else { return false }
        return FileManager.default.isExecutableFile(atPath: itemPath)
    }

    func setFileTagsAsync(_ tags: [String]) async throws {
        guard archiveEntry == nil else { throw CocoaError(.fileWriteNoPermission) }
        let path = try getRequiredPath()
        let storage = Ioc.default.getRequiredService(IStorageService.self)
        guard let storable = try await storage.tryGetStorableAsync(path) else { throw CocoaError(.fileNoSuchFile) }
        try await Ioc.default.getRequiredService(IFileTagsService.self).setFileTagAsync(storable, tags)
        if itemPath == path { fileTags = try FileTagsHelper.readFileTag(path) }
    }

    func calculateSize(using provider: any ISizeProvider) async throws {
        guard isFolder, !isDriveRoot, !isCalculatingSize, let itemPath else { return }
        isCalculatingSize = true
        defer { isCalculatingSize = false }
        let size = try await provider.updateAsync(itemPath)
        guard self.itemPath == itemPath, let size else { return }
        fileSizeBytes = size
        isSizeKnown = true
    }

    func updateContainsFilesFolders() async throws {
        guard isFolder, let itemPath else { return }
        let contains = try await FolderHelpers.checkForFilesFolders(itemPath)
        if self.itemPath == itemPath { containsFilesOrFolders = contains }
    }
}

// macOS: Recycle Bin item metadata -> Trash item metadata supplied when available.
@MainActor
@Observable
final class RecycleBinItem: ListedItem {
    var itemDateDeletedReal: Date?
    var itemOriginalPath: String?

    var itemDateDeleted: String? { itemDateDeletedReal.map(dateTimeFormatter.toShortLabel) }
    var itemOriginalFolder: String? {
        guard let itemOriginalPath, itemOriginalPath.hasPrefix("/") else { return itemOriginalPath }
        return URL(fileURLWithPath: itemOriginalPath).deletingLastPathComponent().path
    }

    var itemOriginalFolderName: String? { itemOriginalFolder.map { ($0 as NSString).lastPathComponent } }
}

// macOS: Windows shortcut models -> Finder alias and symbolic link metadata.
@MainActor
protocol IShortcutItem: IListedItem {
    var targetPath: String? { get set }
    var isUrl: Bool { get }
    var isSymLink: Bool { get }
}

@MainActor
@Observable
final class ShortcutItem: ListedItem, IShortcutItem {
    var targetPath: String?
    var isUrl: Bool { false }
    var isSymLink: Bool { isSymbolicLink }
}

@MainActor
protocol IGitItem: IListedItem {
    var statusPropertiesInitialized: Bool { get set }
    var commitPropertiesInitialized: Bool { get set }
    var unmergedGitStatusName: String? { get set }
    var gitLastCommitDate: Date? { get set }
    var gitLastCommitDateHumanized: String? { get }
    var gitLastCommitMessage: String? { get set }
    var gitLastCommitAuthor: String? { get set }
    var gitLastCommitSha: String? { get set }
    var gitLastCommitFullSha: String? { get set }
}

@MainActor
@Observable
class GitItem: ListedItem, IGitItem {
    var statusPropertiesInitialized = false
    var commitPropertiesInitialized = false
    var unmergedGitStatusName: String?
    var gitLastCommitDate: Date?
    var gitLastCommitMessage: String?
    var gitLastCommitAuthor: String?
    var gitLastCommitSha: String?
    var gitLastCommitFullSha: String?

    var gitLastCommitDateHumanized: String? { gitLastCommitDate.map(dateTimeFormatter.toShortLabel) }
}

@MainActor
@Observable
final class GitShortcutItem: GitItem, IShortcutItem {
    var targetPath: String?
    var isUrl: Bool { false }
    var isSymLink: Bool { isSymbolicLink }
}
