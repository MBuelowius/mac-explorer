// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
enum GroupingHelper {
    static let emptyPropertyGroupIndex = Int.max
    private static let ratingId = "System.Rating"
    private static let defaultFormatter = SystemDateTimeFormatter()

    private static var formatter: any IDateTimeFormatter {
        Ioc.default.getService(IDateTimeFormatter.self) ?? defaultFormatter
    }

    static func getItemGroupKeySelector(
        _ option: GroupOption, _ unit: GroupByDateUnit, propertyId: String? = nil
    ) -> ((ListedItem) -> String?)? {
        switch option {
        case .name: return { $0.name?.prefix(1).uppercased() }
        case .size: return { $0.isFolder ? $0.fileSizeDisplay : getGroupSizeKey($0.fileSizeBytes) }
        case .dateCreated: return { dateLabel($0.itemDateCreatedReal, unit)?.text ?? unspecified }
        case .dateModified: return { dateLabel($0.itemDateModifiedReal, unit)?.text ?? unspecified }
        case .dateDeleted: return { dateLabel($0.asRecycleBinItem?.itemDateDeletedReal, unit)?.text ?? unspecified }
        case .fileType: return { $0.isFolder && !$0.isShortcut ? $0.itemType : $0.fileExtension?.lowercased() ?? " " }
        case .fileTag: return { $0.fileTagsUI?.first?.uid ?? "Untagged" }
        case .originalFolder: return { $0.asRecycleBinItem?.itemOriginalFolder ?? unspecified }
        case .folderPath: return { parentPath($0) ?? unspecified }
        case .property:
            guard let propertyId, !propertyId.isEmpty else { return nil }
            return { propertyGroupKey($0, propertyId, unit) }
        case .syncStatus: return { $0.syncStatusUI.syncStatusString }
        case .none: return nil
        }
    }

    static func getGroupInfoSelector(
        _ option: GroupOption, _ unit: GroupByDateUnit, propertyId: String? = nil
    ) -> (initial: ((GroupedCollection<ListedItem>) -> Void)?, extended: ((GroupedCollection<ListedItem>) -> Void)?) {
        guard option != .none, option != .name,
              option != .property || propertyId?.isEmpty == false else { return (nil, nil) }
        let update: (GroupedCollection<ListedItem>) -> Void = { group in
            guard let item = group.items.first else { return }
            let model = group.model
            switch option {
            case .fileType:
                model.text = item.itemType ?? model.text
                model.subtext = item.fileExtension
                model.icon = item.isShortcut ? "arrow.turn.up.right" : nil
                model.sortIndexOverride = item.isFolder ? 0 : 1
            case .size where !item.isFolder:
                let info = getGroupSizeInfo(item.fileSizeBytes)
                model.text = info.range
                model.subtext = info.range
                model.sortIndexOverride = info.index
            case .dateCreated:
                applyDateLabel(item.itemDateCreatedReal, unit, to: model)
            case .dateModified:
                applyDateLabel(item.itemDateModifiedReal, unit, to: model)
            case .dateDeleted:
                applyDateLabel(item.asRecycleBinItem?.itemDateDeletedReal, unit, to: model)
            case .fileTag:
                model.showCountTextBelow = true
                model.text = item.fileTagsUI?.first?.name ?? "Untagged".getLocalizedResource()
            case .syncStatus:
                model.showCountTextBelow = true
                model.text = item.syncStatusUI.syncStatusString
                model.icon = item.syncStatusUI.glyph
            case .originalFolder:
                model.showCountTextBelow = true
                model.text = item.asRecycleBinItem?.itemOriginalFolderName ?? unspecified
                model.subtext = item.asRecycleBinItem?.itemOriginalFolder
            case .folderPath:
                model.showCountTextBelow = true
                let path = parentPath(item)
                model.text = path.map { $0 == "/" ? $0 : ($0 as NSString).lastPathComponent } ?? unspecified
                model.subtext = path
            case .property:
                if let propertyId {
                    model.showCountTextBelow = true
                    let value = ColumnValueHelper.getValue(item, propertyId)
                    if let date = value as? Date {
                        applyDateLabel(date, unit, to: model)
                    } else {
                        model.text = propertyGroupKey(item, propertyId, unit)
                        if isEmptyPropertyValue(value, propertyId) {
                            model.sortIndexOverride = emptyPropertyGroupIndex
                        } else if let number = value as? Int {
                            model.sortIndexOverride = min(number, emptyPropertyGroupIndex - 1)
                        }
                    }
                }
            default: break
            }
        }
        let extended: ((GroupedCollection<ListedItem>) -> Void)? = option == .fileType ? { group in
            if let type = group.items.first?.itemType { group.model.text = type }
        } : nil
        return (update, extended)
    }

    static func getGroupSizeInfo(_ size: Int64) -> (key: String, text: String, range: String, index: Int) {
        if let position = sizeGroups.firstIndex(where: { size > $0.bytes }) {
            let group = sizeGroups[position]
            let range = position == 0 ? "\(group.label) +" : "\(group.label) - \(sizeGroups[position - 1].label)"
            return (String(group.bytes), group.key.getLocalizedResource(), range, sizeGroups.count - position)
        }
        return ("0", "ItemSizeText_Tiny".getLocalizedResource(), "0 B - 16 KiB", 0)
    }

    static func getGroupSizeKey(_ size: Int64) -> String {
        String(sizeGroups.first(where: { size > $0.bytes })?.bytes ?? 0)
    }

    private static let sizeGroups: [(bytes: Int64, key: String, label: String)] = [
        (5_000_000_000, "ItemSizeText_Huge", "5 GiB"),
        (1_000_000_000, "ItemSizeText_VeryLarge", "1 GiB"),
        (128_000_000, "ItemSizeText_Large", "128 MiB"),
        (1_000_000, "ItemSizeText_Medium", "1 MiB"),
        (16_000, "ItemSizeText_Small", "16 KiB")
    ]

    private static var unspecified: String { "Unspecified".getLocalizedResource() }

    // macOS: Windows path normalization -> Foundation file URL parent paths.
    private static func parentPath(_ item: ListedItem) -> String? {
        guard let path = item.itemPath, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent().path
    }

    private static func dateLabel(_ date: Date?, _ unit: GroupByDateUnit) -> (any ITimeSpanLabel)? {
        date.map { formatter.toTimeSpanLabel($0, unit) }
    }

    private static func applyDateLabel(_ date: Date?, _ unit: GroupByDateUnit, to model: GroupedHeaderViewModel) {
        guard let label = dateLabel(date, unit) else {
            model.sortIndexOverride = emptyPropertyGroupIndex
            return
        }
        model.subtext = label.text
        model.icon = label.glyph
        model.sortIndexOverride = label.index
    }

    private static func propertyGroupKey(_ item: ListedItem, _ propertyId: String, _ unit: GroupByDateUnit) -> String {
        let value = ColumnValueHelper.getValue(item, propertyId)
        if isEmptyPropertyValue(value, propertyId) {
            return propertyId == ratingId ? "Unrated".getLocalizedResource() : unspecified
        }
        if let date = value as? Date, let label = dateLabel(date, unit) { return label.text }
        return ColumnValueHelper.getText(item, propertyId) ?? value.map { String(describing: $0) } ?? unspecified
    }

    private static func isEmptyPropertyValue(_ value: Any?, _ propertyId: String) -> Bool {
        ColumnValueHelper.isEmpty(value) || propertyId == ratingId && (value as? Int) == 0
    }
}
