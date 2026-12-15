// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesShared

@MainActor
final class FileProperties: BaseProperties, IFileProperties {
    let item: ListedItem

    init(viewModel: SelectedItemsPropertiesViewModel, item: ListedItem, instance: any IShellPage) {
        self.item = item
        super.init(viewModel: viewModel, appInstance: instance)
        getBaseProperties()
    }

    override func getBaseProperties() {
        guard let itemPath = item.itemPath else { return }
        viewModel.itemName = item.name
        viewModel.originalItemName = item.name
        viewModel.itemType = item.itemType
        viewModel.itemLocation = (item as? RecycleBinItem)?.itemOriginalFolder ?? (itemPath as NSString).deletingLastPathComponent
        viewModel.itemModifiedTimestampReal = item.itemDateModifiedReal
        viewModel.itemCreatedTimestampReal = item.itemDateCreatedReal
        viewModel.isDownloadedFile = Self.isQuarantined(itemPath)
        let fileURL = URL(fileURLWithPath: itemPath)
        viewModel.opensWithApplication = NSWorkspace.shared.urlForApplication(toOpen: fileURL)
        viewModel.opensWithApplicationEditedValue = viewModel.opensWithApplication

        guard let shortcutItem = item as? any IShortcutItem else { return }
        let target = shortcutItem.targetPath
        let isApplication = target.map { URL(fileURLWithPath: $0).pathExtension == "app" } ?? false
        viewModel.shortcutItemType = isApplication ? "Application".getLocalizedResource() : "File".getLocalizedResource()
        viewModel.shortcutItemPath = target
        viewModel.shortcutItemPathEditedValue = target
        viewModel.isShortcutItemPathReadOnly = shortcutItem.isSymLink
    }

    override func getSpecialPropertiesAsync() async {
        guard let itemPath = item.itemPath else { return }
        let status = item.syncStatusUI.syncStatus
        let isOnDevice = status != .fileOnline && status != .folderOnline

        let attributes = Self.getAttributes(itemPath)
        viewModel.isReadOnly = attributes.isReadOnly
        viewModel.isReadOnlyEditedValue = attributes.isReadOnly
        viewModel.isHidden = attributes.isHidden
        viewModel.isHiddenEditedValue = attributes.isHidden
        viewModel.isLocked = attributes.isLocked
        viewModel.isLockedEditedValue = attributes.isLocked
        viewModel.isContentCompressed = attributes.isCompressed
        viewModel.itemSizeVisibility = true
        viewModel.itemSize = SelectedItemsPropertiesViewModel.toLongSizeString(item.fileSizeBytes)
        if isOnDevice, let sizeOnDisk = Self.sizeOnDisk(itemPath) {
            viewModel.itemSizeOnDisk = SelectedItemsPropertiesViewModel.toLongSizeString(sizeOnDisk)
        }

        viewModel.iconData = try? await FileThumbnailHelper.getIconAsync(itemPath)

        let values = try? URL(fileURLWithPath: itemPath).resourceValues(forKeys: [.contentAccessDateKey, .creationDateKey])
        viewModel.itemAccessedTimestampReal = values?.contentAccessDate ?? item.itemDateAccessedReal
        if item.isShortcut { return }
        viewModel.itemCreatedTimestampReal = values?.creationDate ?? item.itemDateCreatedReal

        // macOS: ZipStorageFolder's uncompressed size -> zipinfo's totals line, as no framework reads zip directories.
        var ext: String?
        if isOnDevice, FileExtensionHelpers.isBrowsableZipFile(item.fileExtension, ext: &ext),
           let size = await Self.uncompressedZipSize(itemPath) {
            viewModel.uncompressedItemSize = SelectedItemsPropertiesViewModel.toLongSizeString(size)
            viewModel.isUncompressedItemSizeVisibile = true
        }
    }

    func getSystemFilePropertiesAsync() async {
        guard let itemPath = item.itemPath else { return }
        let list = await FileProperty.retrieveAndInitializePropertiesAsync(itemPath, forPreviewPane: false)
        viewModel.propertySections = FilePropertySection.group(list, fileExtension: item.fileExtension)
    }

    func syncPropertyChangesAsync() async throws {
        guard let itemPath = item.itemPath else { return }
        try FileProperty.save(viewModel.propertySections.flatMap(\.properties), to: [itemPath])
    }

    @concurrent
    nonisolated static func uncompressedZipSize(_ path: String) async -> Int64? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        process.arguments = ["-t", path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        // "3 files, 12345 bytes uncompressed, 6789 bytes compressed:  45.0%"
        guard let match = output.firstMatch(of: /(\d+) bytes uncompressed/) else { return nil }
        return Int64(match.1)
    }
}
