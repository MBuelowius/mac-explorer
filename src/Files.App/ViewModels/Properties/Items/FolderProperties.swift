// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
final class FolderProperties: BaseProperties {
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

        if let shortcutItem = item as? any IShortcutItem {
            viewModel.shortcutItemType = "Folder".getLocalizedResource()
            viewModel.shortcutItemPath = shortcutItem.targetPath
            viewModel.shortcutItemPathEditedValue = shortcutItem.targetPath
            viewModel.isShortcutItemPathReadOnly = shortcutItem.isSymLink
        }
    }

    override func getSpecialPropertiesAsync() async {
        guard let itemPath = item.itemPath else { return }
        let attributes = Self.getAttributes(itemPath)
        viewModel.isHidden = attributes.isHidden
        viewModel.isHiddenEditedValue = attributes.isHidden
        viewModel.isLocked = attributes.isLocked
        viewModel.isLockedEditedValue = attributes.isLocked
        viewModel.isContentCompressed = attributes.isCompressed

        viewModel.iconData = try? await FileThumbnailHelper.getIconAsync(itemPath)

        let status = item.syncStatusUI.syncStatus
        if item.isShortcut {
            viewModel.itemSizeVisibility = true
            viewModel.itemSize = SelectedItemsPropertiesViewModel.toLongSizeString(item.fileSizeBytes)
            if status != .fileOnline && status != .folderOnline, let sizeOnDisk = Self.sizeOnDisk(itemPath) {
                viewModel.itemSizeOnDisk = SelectedItemsPropertiesViewModel.toLongSizeString(sizeOnDisk)
            }
            viewModel.itemAccessedTimestampReal = item.itemDateAccessedReal
            guard let target = (item as? any IShortcutItem)?.targetPath, !target.isEmpty else { return }
        }

        let folderPath = (item as? any IShortcutItem)?.targetPath ?? itemPath
        let values = try? URL(fileURLWithPath: folderPath).resourceValues(forKeys: [.creationDateKey, .contentAccessDateKey,
                                                                                    .contentModificationDateKey])
        if let values {
            viewModel.itemCreatedTimestampReal = values.creationDate
            viewModel.itemAccessedTimestampReal = values.contentAccessDate
            viewModel.itemModifiedTimestampReal = values.contentModificationDate
        }
        // Only load the size for items on the device
        if status != .fileOnline && status != .folderOnline && status != .folderOfflinePartial {
            await getFolderSizeAsync(folderPath)
        }
    }

    private func getFolderSizeAsync(_ folderPath: String) async {
        viewModel.itemSizeVisibility = true
        viewModel.itemSizeProgressVisibility = true
        viewModel.itemSizeOnDiskProgressVisibility = true
        await calculateFolderSizeAsync(folderPath)
        viewModel.itemSize = SelectedItemsPropertiesViewModel.toLongSizeString(viewModel.itemSizeBytes)
        viewModel.itemSizeOnDisk = SelectedItemsPropertiesViewModel.toLongSizeString(viewModel.itemSizeOnDiskBytes)
        viewModel.itemSizeProgressVisibility = false
        viewModel.itemSizeOnDiskProgressVisibility = false
        setItemsCountString()
    }
}
