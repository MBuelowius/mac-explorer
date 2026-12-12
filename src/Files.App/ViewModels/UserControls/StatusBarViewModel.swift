// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
struct StatusBarViewModel {
    let directoryItemCount: String
    let selectedItemsCount: String?
    let itemSize: String?

    init(page: any IShellPage, format: StatusBarItemCountFormat) {
        let items = page.listedItems
        switch format {
        case .total:
            let count = items.count
            directoryItemCount = "\(count.formatted()) \("Items".getLocalizedFormatResource(count))"
        case .filesAndFolders:
            let folders = items.count(where: \.isFolder)
            directoryItemCount = "PropertiesFilesAndFoldersCountString".getLocalizedFormatResource([items.count - folders, folders])
        }

        let selection = page.selectedItems
        selectedItemsCount = selection.isEmpty ? nil : "SelectedItems".getLocalizedFormatResource(selection.count)
        if !selection.isEmpty, selection.allSatisfy(\.isSizeKnown) {
            itemSize = ByteCountFormatter.string(fromByteCount: selection.reduce(0) { $0 + $1.fileSizeBytes }, countStyle: .file)
        } else {
            itemSize = nil
        }
    }
}
