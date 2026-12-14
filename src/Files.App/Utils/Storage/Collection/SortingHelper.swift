// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
enum SortingHelper {
    static func getSortFunc(_ option: SortOption) -> (ListedItem) -> Any? {
        switch option {
        case .dateModified: { $0.itemDateModifiedReal }
        case .dateCreated: { $0.itemDateCreatedReal }
        case .fileType: { $0.itemType }
        case .size: { $0.fileSizeBytes }
        case .fileTag: { $0.fileTags.first.map(FileTagsHelper.name) }
        case .path: { $0.itemPath }
        case .originalFolder: { $0.asRecycleBinItem?.itemOriginalFolder }
        case .dateDeleted: { $0.asRecycleBinItem?.itemDateDeletedReal }
        case .syncStatus: { $0.syncStatusUI.syncStatus.rawValue }
        case .name, .property: { $0.name }
        }
    }

    static func orderFileList(
        _ items: [ListedItem], _ option: SortOption, _ direction: SortDirection,
        sortDirectoriesAlongsideFiles: Bool, sortFilesFirst: Bool, sortPropertyId: String? = nil
    ) -> [ListedItem] {
        let value: (ListedItem) -> Any?
        let emptyLast: Bool
        if option == .property, let sortPropertyId, !sortPropertyId.isEmpty {
            value = { ColumnValueHelper.getValue($0, sortPropertyId) }
            emptyLast = true
        } else if option == .fileTag {
            let tags = Ioc.default.getService(IFileTagsSettingsService.self)?.fileTagList ?? []
            let order = Dictionary(tags.enumerated().map { (($0.element.name ?? "").lowercased(), $0.offset) }, uniquingKeysWith: min)
            value = { $0.fileTags.map { order[FileTagsHelper.name($0).lowercased()] ?? Int.max }.min() }
            emptyLast = true
        } else {
            value = getSortFunc(option)
            emptyLast = false
        }

        let comparer = ColumnValueComparer()
        let ascending = direction == .ascending
        return items.map { (item: $0, value: value($0)) }.sorted { left, right in
            if !sortDirectoriesAlongsideFiles {
                let leftIsFolder = left.item.isFolder && !left.item.isShortcut
                let rightIsFolder = right.item.isFolder && !right.item.isShortcut
                if leftIsFolder != rightIsFolder { return leftIsFolder != sortFilesFirst }
            }
            if emptyLast {
                let leftIsEmpty = ColumnValueHelper.isEmpty(left.value)
                let rightIsEmpty = ColumnValueHelper.isEmpty(right.value)
                if leftIsEmpty != rightIsEmpty { return !leftIsEmpty }
            }
            let order = comparer.compare(left.value, right.value)
            let comparison = order == .orderedSame && option != .name
                ? comparer.compare(left.item.name, right.item.name) : order
            return comparison == (ascending ? .orderedAscending : .orderedDescending)
        }.map(\.item)
    }
}
