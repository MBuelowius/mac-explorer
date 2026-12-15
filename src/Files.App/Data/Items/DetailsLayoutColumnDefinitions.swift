// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
struct DetailsLayoutColumnDefinition {
    let id: String
    let headerResourceKey: String
    var isGitColumn = false
    let defaultWidth: Double
    let isVisibleByDefault: Bool
    var sortOption: SortOption?
    var getText: ((ListedItem) -> String?)?
    var textProperties: [String]?
    var getToolTip: ((ListedItem) -> String?)?
    var minWidth = 50.0
    var maxWidth = 800.0
    var isResizable = true
}

@MainActor
enum DetailsLayoutColumnDefinitions {
    private typealias IDs = DetailsLayoutColumnIds

    static let builtIn: [DetailsLayoutColumnDefinition] = [
        .init(id: IDs.icon, headerResourceKey: "", defaultWidth: 24, isVisibleByDefault: true, isResizable: false),
        .init(id: IDs.name, headerResourceKey: "Name", defaultWidth: 240, isVisibleByDefault: true, sortOption: .name, maxWidth: 1000),
        // macOS: the themed status icon with its name as tooltip -> the name as text.
        .init(id: IDs.gitStatus, headerResourceKey: "GitStatus", isGitColumn: true, defaultWidth: 80, isVisibleByDefault: false,
              getText: { $0.asGitItem?.unmergedGitStatusName }, textProperties: ["unmergedGitStatusName"]),
        .init(id: IDs.gitLastCommitDate, headerResourceKey: "DateCommitted", isGitColumn: true, defaultWidth: 140,
              isVisibleByDefault: false, getText: { $0.asGitItem?.gitLastCommitDateHumanized }, textProperties: ["gitLastCommitDateHumanized"]),
        .init(id: IDs.gitLastCommitMessage, headerResourceKey: "CommitMessage", isGitColumn: true, defaultWidth: 140,
              isVisibleByDefault: false, getText: { $0.asGitItem?.gitLastCommitMessage }, textProperties: ["gitLastCommitMessage"]),
        .init(id: IDs.gitCommitAuthor, headerResourceKey: "Author", isGitColumn: true, defaultWidth: 140,
              isVisibleByDefault: false, getText: { $0.asGitItem?.gitLastCommitAuthor }, textProperties: ["gitLastCommitAuthor"]),
        .init(id: IDs.gitLastCommitSha, headerResourceKey: "CommitSha", isGitColumn: true, defaultWidth: 80,
              isVisibleByDefault: false, getText: { $0.asGitItem?.gitLastCommitSha },
              textProperties: ["gitLastCommitSha", "gitLastCommitFullSha"], getToolTip: { $0.asGitItem?.gitLastCommitFullSha }),
        .init(id: IDs.tag, headerResourceKey: "Tag", defaultWidth: 140, isVisibleByDefault: true, sortOption: .fileTag),
        .init(id: IDs.path, headerResourceKey: "Path", defaultWidth: 200, isVisibleByDefault: true, sortOption: .path,
              getText: { $0.itemPath }, textProperties: ["itemPath"], maxWidth: 500),
        .init(id: IDs.originalPath, headerResourceKey: "OriginalPath", defaultWidth: 200, isVisibleByDefault: false,
              sortOption: .originalFolder, getText: { $0.asRecycleBinItem?.itemOriginalPath },
              textProperties: ["itemOriginalPath"], maxWidth: 500),
        .init(id: IDs.dateDeleted, headerResourceKey: "DateDeleted", defaultWidth: 200, isVisibleByDefault: false,
              sortOption: .dateDeleted, getText: { $0.asRecycleBinItem?.itemDateDeleted }, textProperties: ["itemDateDeleted"]),
        .init(id: IDs.dateModified, headerResourceKey: "DateModifiedLowerCase", defaultWidth: 200, isVisibleByDefault: true,
              sortOption: .dateModified, getText: { $0.itemDateModified }, textProperties: ["itemDateModified"]),
        .init(id: IDs.dateCreated, headerResourceKey: "DateCreated", defaultWidth: 200, isVisibleByDefault: false,
              sortOption: .dateCreated, getText: { $0.itemDateCreated }, textProperties: ["itemDateCreated"]),
        .init(id: IDs.itemType, headerResourceKey: "Type", defaultWidth: 140, isVisibleByDefault: true,
              sortOption: .fileType, getText: { $0.itemType }, textProperties: ["itemType"]),
        .init(id: IDs.size, headerResourceKey: "Size", defaultWidth: 100, isVisibleByDefault: true, sortOption: .size),
        .init(id: IDs.status, headerResourceKey: "Status", defaultWidth: 50, isVisibleByDefault: true, sortOption: .syncStatus, maxWidth: 80)
    ]

    private static let definitions = Dictionary(uniqueKeysWithValues: builtIn.map { ($0.id, $0) })

    static func get(_ id: String?) -> DetailsLayoutColumnDefinition? { id.flatMap { definitions[$0] } }
    static func isBuiltIn(_ id: String?) -> Bool { get(id) != nil }

    static func getHeader(_ id: String) -> String {
        guard let key = get(id)?.headerResourceKey, !key.isEmpty else { return "" }
        return key.getLocalizedResource()
    }
}
