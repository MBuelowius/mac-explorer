// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
class CombinedProperties: BaseProperties {
    let list: [ListedItem]

    init(viewModel: SelectedItemsPropertiesViewModel, listedItems: [ListedItem], instance: any IShellPage) {
        list = listedItems
        super.init(viewModel: viewModel, appInstance: instance)
        getBaseProperties()
    }

    override final func getBaseProperties() {
        viewModel.loadCombinedItemsGlyph = true
        let types = Set(list.map { $0.itemType ?? "" })
        viewModel.itemType = types.count == 1
            ? "PropertiesDriveItemTypesEquals".getLocalizedFormatResource(types.first ?? "")
            : "PropertiesDriveItemTypeDifferent".getLocalizedResource()
        let locations = Set(list.compactMap { item in
            (item as? RecycleBinItem)?.itemOriginalFolder ?? item.itemPath.map { ($0 as NSString).deletingLastPathComponent }
        })
        if locations.count == 1, let location = locations.first {
            viewModel.itemLocation = "PropertiesCombinedItemLocation".getLocalizedFormatResource(location)
        }
    }

    override func getSpecialPropertiesAsync() async {
        let paths = list.compactMap(\.itemPath)
        let attributes = paths.map(Self.getAttributes)
        if list.allSatisfy({ !$0.isFolder }) {
            viewModel.isReadOnly = Self.combinedState(attributes.map(\.isReadOnly))
            viewModel.isReadOnlyEditedValue = viewModel.isReadOnly
        }
        viewModel.isHidden = Self.combinedState(attributes.map(\.isHidden))
        viewModel.isHiddenEditedValue = viewModel.isHidden
        viewModel.isLocked = Self.combinedState(attributes.map(\.isLocked))
        viewModel.isLockedEditedValue = viewModel.isLocked
        viewModel.isContentCompressed = Self.combinedState(attributes.map(\.isCompressed))

        viewModel.lastSeparatorVisibility = false
        viewModel.itemSizeVisibility = true
        viewModel.filesCount += list.count { !$0.isFolder || $0.isArchive }
        viewModel.foldersCount += list.count { $0.isFolder && !$0.isArchive }

        let isOnDevice: (ListedItem) -> Bool = { ![.fileOnline, .folderOnline].contains($0.syncStatusUI.syncStatus) }
        let files = list.filter { !$0.isFolder }
        let filesSize = files.reduce(Int64(0)) { $0 + $1.fileSizeBytes }
        let filesSizeOnDisk = files.filter(isOnDevice).compactMap(\.itemPath).reduce(Int64(0)) { $0 + (Self.sizeOnDisk($1) ?? 0) }
        viewModel.itemSizeBytes = filesSize
        viewModel.itemSizeOnDiskBytes = filesSizeOnDisk

        viewModel.itemSizeProgressVisibility = true
        viewModel.itemSizeOnDiskProgressVisibility = true
        for folder in list where folder.isFolder && isOnDevice(folder) && folder.syncStatusUI.syncStatus != .folderOfflinePartial {
            guard let path = folder.itemPath, !Task.isCancelled else { continue }
            await calculateFolderSizeAsync(path)
        }
        viewModel.itemSizeProgressVisibility = false
        viewModel.itemSizeOnDiskProgressVisibility = false
        viewModel.itemSize = SelectedItemsPropertiesViewModel.toLongSizeString(viewModel.itemSizeBytes)
        viewModel.itemSizeOnDisk = SelectedItemsPropertiesViewModel.toLongSizeString(viewModel.itemSizeOnDiskBytes)
        setItemsCountString()
    }

    // All true, all false, or mixed (nil), as the tri-state attribute checkboxes show it.
    nonisolated static func combinedState(_ values: [Bool]) -> Bool? {
        if values.allSatisfy({ $0 }) { return true }
        if values.allSatisfy({ !$0 }) { return false }
        return nil
    }
}
