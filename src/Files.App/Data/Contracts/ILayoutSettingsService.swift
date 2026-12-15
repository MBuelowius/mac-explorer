// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol ILayoutSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var syncFolderPreferencesAcrossDirectories: Bool { get set }
    var folderLayoutPreferences: [String: FolderLayoutPreferences] { get set }
    var folderViewPreferences: [String: FolderViewPreferences] { get set }
    var defaultLayoutMode: FolderLayoutModes { get set }
    var defaultSortOption: SortOption { get set }
    var defaultSortColumnId: String { get set }
    var defaultDirectorySortDirection: SortDirection { get set }
    var defaultSortDirectoriesAlongsideFiles: Bool { get set }
    var defaultSortFilesFirst: Bool { get set }
    var defaultGroupOption: GroupOption { get set }
    var defaultGroupColumnId: String { get set }
    var defaultDirectoryGroupDirection: SortDirection { get set }
    var defaultGroupByDateUnit: GroupByDateUnit { get set }
    var showDateColumn: Bool { get set }
    var showDateCreatedColumn: Bool { get set }
    var showTypeColumn: Bool { get set }
    var showSizeColumn: Bool { get set }
    var showGitStatusColumn: Bool { get set }
    var showGitLastCommitDateColumn: Bool { get set }
    var showGitLastCommitMessageColumn: Bool { get set }
    var showGitCommitAuthorColumn: Bool { get set }
    var showGitLastCommitShaColumn: Bool { get set }
    var showFileTagColumn: Bool { get set }
    var showDateDeletedColumn: Bool { get set }
    var showPathColumn: Bool { get set }
    var showOriginalPathColumn: Bool { get set }
    var showSyncStatusColumn: Bool { get set }
    var gitStatusColumnWidth: Double { get set }
    var gitLastCommitDateColumnWidth: Double { get set }
    var gitLastCommitMessageColumnWidth: Double { get set }
    var gitCommitAuthorColumnWidth: Double { get set }
    var gitLastCommitShaColumnWidth: Double { get set }
    var tagColumnWidth: Double { get set }
    var nameColumnWidth: Double { get set }
    var columnOrder: [String]? { get set }
    var defaultPropertyColumns: [String]? { get set }
    var dateModifiedColumnWidth: Double { get set }
    var typeColumnWidth: Double { get set }
    var dateCreatedColumnWidth: Double { get set }
    var sizeColumnWidth: Double { get set }
    var dateDeletedColumnWidth: Double { get set }
    var syncStatusColumnWidth: Double { get set }
    var pathColumnWidth: Double { get set }
    var originalPathColumnWidth: Double { get set }
    var autoSizeColumnsInDetailsLayout: Bool { get set }
    var detailsViewSize: DetailsViewSizeKind { get set }
    var listViewSize: ListViewSizeKind { get set }
    var cardsViewSize: CardsViewSizeKind { get set }
    var gridViewSize: GridViewSizeKind { get set }
    var columnsViewSize: ColumnsViewSizeKind { get set }
}
