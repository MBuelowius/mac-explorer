// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

@MainActor
enum ColumnValueHelper {
    private typealias IDs = DetailsLayoutColumnIds

    static func isGitColumn(_ columnId: String?) -> Bool {
        DetailsLayoutColumnDefinitions.get(columnId)?.isGitColumn == true
    }

    static func getValue(_ item: ListedItem, _ columnId: String) -> Any? {
        switch columnId {
        case IDs.name: item.name
        case IDs.dateModified: item.itemDateModifiedReal
        case IDs.dateCreated: item.itemDateCreatedReal
        case IDs.itemType: item.itemType
        case IDs.size: item.isSizeKnown ? item.fileSizeBytes : nil
        case IDs.tag: item.fileTags.first.map(FileTagsHelper.name)
        case IDs.path: item.itemPath
        case IDs.originalPath: item.asRecycleBinItem?.itemOriginalFolder
        case IDs.dateDeleted: item.asRecycleBinItem?.itemDateDeletedReal
        case IDs.gitStatus: item.asGitItem?.unmergedGitStatusName
        case IDs.gitLastCommitDate: item.asGitItem?.gitLastCommitDate
        case IDs.gitLastCommitMessage: item.asGitItem?.gitLastCommitMessage
        case IDs.gitCommitAuthor: item.asGitItem?.gitLastCommitAuthor
        case IDs.gitLastCommitSha: item.asGitItem?.gitLastCommitSha
        default: nil
        }
    }

    static func getText(_ item: ListedItem, _ columnId: String) -> String? {
        if let getText = DetailsLayoutColumnDefinitions.get(columnId)?.getText { return getText(item) }
        return columnId == IDs.size ? item.fileSize : getValue(item, columnId).map { String(describing: $0) }
    }

    static func isEmpty(_ value: Any?) -> Bool { value == nil || (value as? String)?.isEmpty == true }
}

struct ColumnValueComparer {
    func compare(_ left: Any?, _ right: Any?) -> ComparisonResult {
        switch (left, right) {
        case (nil, nil): .orderedSame
        case (nil, _): .orderedAscending
        case (_, nil): .orderedDescending
        case let (left as NSNumber, right as NSNumber): left.compare(right)
        case let (left as Date, right as Date): left.compare(right)
        case let (left?, right?): String(describing: left).localizedStandardCompare(String(describing: right))
        }
    }
}
