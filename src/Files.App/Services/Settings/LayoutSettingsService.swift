// Copyright (c) Files Community
// Licensed under the MIT License.


@MainActor
final class LayoutSettingsService: BaseObservableJsonSettings, ILayoutSettingsService {
    var syncFolderPreferencesAcrossDirectories: Bool {
        get { get(false, key: "SyncFolderPreferencesAcrossDirectories") }
        set { set(newValue, key: "SyncFolderPreferencesAcrossDirectories") }
    }

    var folderLayoutPreferences: [String: FolderLayoutPreferences] {
        get { get([:], key: "FolderLayoutPreferences") }
        set { set(newValue, key: "FolderLayoutPreferences") }
    }

    var folderViewPreferences: [String: FolderViewPreferences] {
        get { get([:], key: "FolderViewPreferences") }
        set { set(newValue, key: "FolderViewPreferences") }
    }

    var defaultLayoutMode: FolderLayoutModes {
        get { get(.adaptive, key: "DefaultLayoutMode") }
        set { set(newValue, key: "DefaultLayoutMode") }
    }

    var defaultSortOption: SortOption {
        get { get(.name, key: "DefaultSortOption") }
        set { set(newValue, key: "DefaultSortOption") }
    }

    var defaultSortColumnId: String {
        get { get("", key: "DefaultSortColumnId") }
        set { set(newValue, key: "DefaultSortColumnId") }
    }

    var defaultDirectorySortDirection: SortDirection {
        get { get(.ascending, key: "DefaultDirectorySortDirection") }
        set { set(newValue, key: "DefaultDirectorySortDirection") }
    }

    var defaultSortDirectoriesAlongsideFiles: Bool {
        get { get(false, key: "DefaultSortDirectoriesAlongsideFiles") }
        set { set(newValue, key: "DefaultSortDirectoriesAlongsideFiles") }
    }

    var defaultSortFilesFirst: Bool {
        get { get(false, key: "DefaultSortFilesFirst") }
        set { set(newValue, key: "DefaultSortFilesFirst") }
    }

    var defaultGroupOption: GroupOption {
        get { get(.none, key: "DefaultGroupOption") }
        set { set(newValue, key: "DefaultGroupOption") }
    }

    var defaultGroupColumnId: String {
        get { get("", key: "DefaultGroupColumnId") }
        set { set(newValue, key: "DefaultGroupColumnId") }
    }

    var defaultDirectoryGroupDirection: SortDirection {
        get { get(.ascending, key: "DefaultDirectoryGroupDirection") }
        set { set(newValue, key: "DefaultDirectoryGroupDirection") }
    }

    var defaultGroupByDateUnit: GroupByDateUnit {
        get { get(.year, key: "DefaultGroupByDateUnit") }
        set { set(newValue, key: "DefaultGroupByDateUnit") }
    }

    var gitStatusColumnWidth: Double {
        get { get(80, key: "GitStatusColumnWidth") }
        set {
            if showGitStatusColumn { set(newValue, key: "GitStatusColumnWidth") }
        }
    }

    var gitLastCommitDateColumnWidth: Double {
        get { get(140, key: "GitLastCommitDateColumnWidth") }
        set {
            if showGitLastCommitDateColumn { set(newValue, key: "GitLastCommitDateColumnWidth") }
        }
    }

    var gitLastCommitMessageColumnWidth: Double {
        get { get(140, key: "GitLastCommitMessageColumnWidth") }
        set {
            if showGitLastCommitMessageColumn { set(newValue, key: "GitLastCommitMessageColumnWidth") }
        }
    }

    var gitCommitAuthorColumnWidth: Double {
        get { get(140, key: "GitCommitAuthorColumnWidth") }
        set {
            if showGitCommitAuthorColumn { set(newValue, key: "GitCommitAuthorColumnWidth") }
        }
    }

    var gitLastCommitShaColumnWidth: Double {
        get { get(80, key: "GitLastCommitShaColumnWidth") }
        set {
            if showGitLastCommitShaColumn { set(newValue, key: "GitLastCommitShaColumnWidth") }
        }
    }

    var tagColumnWidth: Double {
        get { get(140, key: "TagColumnWidth") }
        set {
            if showFileTagColumn { set(newValue, key: "TagColumnWidth") }
        }
    }

    var nameColumnWidth: Double {
        get { get(240, key: "NameColumnWidth") }
        set { set(newValue, key: "NameColumnWidth") }
    }

    var columnOrder: [String]? {
        get { get(nil, key: "ColumnOrder") }
        set { set(newValue, key: "ColumnOrder") }
    }

    // macOS: Windows Property System column IDs -> retained in JSON for compatibility.
    var defaultPropertyColumns: [String]? {
        get { get(nil, key: "DefaultPropertyColumns") }
        set { set(newValue, key: "DefaultPropertyColumns") }
    }

    var dateModifiedColumnWidth: Double {
        get { get(200, key: "DateModifiedColumnWidth") }
        set {
            if showDateColumn { set(newValue, key: "DateModifiedColumnWidth") }
        }
    }

    var typeColumnWidth: Double {
        get { get(140, key: "TypeColumnWidth") }
        set {
            if showTypeColumn { set(newValue, key: "TypeColumnWidth") }
        }
    }

    var dateCreatedColumnWidth: Double {
        get { get(200, key: "DateCreatedColumnWidth") }
        set {
            if showDateCreatedColumn { set(newValue, key: "DateCreatedColumnWidth") }
        }
    }

    var sizeColumnWidth: Double {
        get { get(100, key: "SizeColumnWidth") }
        set {
            if showSizeColumn { set(newValue, key: "SizeColumnWidth") }
        }
    }

    var dateDeletedColumnWidth: Double {
        get { get(200, key: "DateDeletedColumnWidth") }
        set {
            if showDateDeletedColumn { set(newValue, key: "DateDeletedColumnWidth") }
        }
    }

    var pathColumnWidth: Double {
        get { get(200, key: "PathColumnWidth") }
        set {
            if showPathColumn { set(newValue, key: "PathColumnWidth") }
        }
    }

    var originalPathColumnWidth: Double {
        get { get(200, key: "OriginalPathColumnWidth") }
        set {
            if showOriginalPathColumn { set(newValue, key: "OriginalPathColumnWidth") }
        }
    }

    var syncStatusColumnWidth: Double {
        get { get(50, key: "SyncStatusColumnWidth") }
        set {
            if showSyncStatusColumn { set(newValue, key: "SyncStatusColumnWidth") }
        }
    }

    var showDateColumn: Bool {
        get { get(true, key: "ShowDateColumn") }
        set { set(newValue, key: "ShowDateColumn") }
    }

    var showDateCreatedColumn: Bool {
        get { get(false, key: "ShowDateCreatedColumn") }
        set { set(newValue, key: "ShowDateCreatedColumn") }
    }

    var showTypeColumn: Bool {
        get { get(true, key: "ShowTypeColumn") }
        set { set(newValue, key: "ShowTypeColumn") }
    }

    var showSizeColumn: Bool {
        get { get(true, key: "ShowSizeColumn") }
        set { set(newValue, key: "ShowSizeColumn") }
    }

    var showGitStatusColumn: Bool {
        get { get(false, key: "ShowGitStatusColumn") }
        set { set(newValue, key: "ShowGitStatusColumn") }
    }

    var showGitLastCommitDateColumn: Bool {
        get { get(false, key: "ShowGitLastCommitDateColumn") }
        set { set(newValue, key: "ShowGitLastCommitDateColumn") }
    }

    var showGitLastCommitMessageColumn: Bool {
        get { get(false, key: "ShowGitLastCommitMessageColumn") }
        set { set(newValue, key: "ShowGitLastCommitMessageColumn") }
    }

    var showGitCommitAuthorColumn: Bool {
        get { get(false, key: "ShowGitCommitAuthorColumn") }
        set { set(newValue, key: "ShowGitCommitAuthorColumn") }
    }

    var showGitLastCommitShaColumn: Bool {
        get { get(false, key: "ShowGitLastCommitShaColumn") }
        set { set(newValue, key: "ShowGitLastCommitShaColumn") }
    }

    var showFileTagColumn: Bool {
        get { get(true, key: "ShowFileTagColumn") }
        set { set(newValue, key: "ShowFileTagColumn") }
    }

    var showDateDeletedColumn: Bool {
        get { get(true, key: "ShowDateDeletedColumn") }
        set { set(newValue, key: "ShowDateDeletedColumn") }
    }

    var showPathColumn: Bool {
        get { get(true, key: "ShowPathColumn") }
        set { set(newValue, key: "ShowPathColumn") }
    }

    var showOriginalPathColumn: Bool {
        get { get(true, key: "ShowOriginalPathColumn") }
        set { set(newValue, key: "ShowOriginalPathColumn") }
    }

    var showSyncStatusColumn: Bool {
        get { get(true, key: "ShowSyncStatusColumn") }
        set { set(newValue, key: "ShowSyncStatusColumn") }
    }

    var autoSizeColumnsInDetailsLayout: Bool {
        get { get(false, key: "AutoSizeColumnsInDetailsLayout") }
        set { set(newValue, key: "AutoSizeColumnsInDetailsLayout") }
    }

    var detailsViewSize: DetailsViewSizeKind {
        get { get(.small, key: "DetailsViewSize") }
        set { set(newValue, key: "DetailsViewSize") }
    }

    var listViewSize: ListViewSizeKind {
        get { get(.small, key: "ListViewSize") }
        set { set(newValue, key: "ListViewSize") }
    }

    var cardsViewSize: CardsViewSizeKind {
        get { get(.small, key: "CardsViewSize") }
        set { set(newValue, key: "CardsViewSize") }
    }

    var gridViewSize: GridViewSizeKind {
        get { get(.large, key: "GridViewSize") }
        set { set(newValue, key: "GridViewSize") }
    }

    var columnsViewSize: ColumnsViewSizeKind {
        get { get(.small, key: "ColumnsViewSize") }
        set { set(newValue, key: "ColumnsViewSize") }
    }
}
