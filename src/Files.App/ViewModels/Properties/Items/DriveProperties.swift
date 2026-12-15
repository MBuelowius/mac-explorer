// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
final class DriveProperties: BaseProperties {
    let drive: DriveItem

    init(viewModel: SelectedItemsPropertiesViewModel, driveItem: DriveItem, instance: any IShellPage) {
        drive = driveItem
        super.init(viewModel: viewModel, appInstance: instance)
        getBaseProperties()
    }

    override func getBaseProperties() {
        viewModel.iconData = drive.icon
        viewModel.itemName = drive.text
        viewModel.originalItemName = drive.text
        viewModel.itemType = drive.typeText
    }

    override func getSpecialPropertiesAsync() async {
        viewModel.itemAttributesVisibility = false
        if viewModel.iconData == nil { viewModel.iconData = try? await FileThumbnailHelper.getIconAsync(drive.id) }
        // macOS: Windows shell volume properties -> DriveItem's URL volume resource values, refreshed on open.
        try? await drive.updatePropertiesAsync()
        guard drive.maxSpace > 0 else {
            viewModel.lastSeparatorVisibility = false
            return
        }
        viewModel.driveFileSystem = drive.filesystem
        viewModel.driveCapacityValue = drive.maxSpace
        viewModel.driveFreeSpaceValue = drive.freeSpace
        viewModel.driveUsedSpaceValue = drive.spaceUsed
    }
}
