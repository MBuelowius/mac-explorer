// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

@MainActor
protocol IShellPage: IMultiPaneInfo {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var contentChanged: PassthroughSubject<Void, Never> { get }
    // macOS: WinUI page and toolbar view models -> command-facing state on the shell protocol.
    var pageType: ContentPageTypes { get }
    var pageLayoutType: LayoutTypes { get }
    var folder: ListedItem? { get }
    var workingDirectory: String? { get }
    var hasItem: Bool { get }
    var listedItems: [ListedItem] { get }
    var selectedItems: [ListedItem] { get }
    var canRefresh: Bool { get }
    var canNavigateBackward: Bool { get }
    var canNavigateForward: Bool { get }
    var canNavigateToParent: Bool { get }
    var isGitRepository: Bool { get }
    var gitRepositoryPath: String? { get }
    var gitBranchName: String? { get }
    var solutionFilePath: String? { get }
    var isCurrentPane: Bool { get }
    var isColumnView: Bool { get }
    var isRenamingItem: Bool { get }
    var canToggleSelection: Bool { get }
    var storageHistoryHelpers: StorageHistoryHelpers? { get }

    var layoutType: LayoutTypes { get set }
    var displayedLayoutType: LayoutTypes { get }
    var sortOption: SortOption { get set }
    var sortDirection: SortDirection { get set }
    var groupOption: GroupOption { get set }
    var groupDirection: SortDirection { get set }
    var groupByDateUnit: GroupByDateUnit { get set }
    var sortDirectoriesAlongsideFiles: Bool { get set }
    var sortFilesFirst: Bool { get set }

    func whenIsCurrent() async
    func refreshIfNoWatcherExistsAsync() async
    func refreshClick() async
    func backClick()
    func forwardClick()
    func upClick()
    func updatePathUIToWorkingDirectoryAsync(_ newWorkingDir: String?, singleItemOverride: String?) async
    func navigateToPath(_ path: String)
    func navigateHome()
    func navigateToReleaseNotes()
    func navigateToSettings(_ selectItem: String?)
    func removeLastPageFromBackStack()
    func resetNavigationStackLayoutMode()
    func submitSearch(_ query: String)
    func focusSearch()
    func editPath(initialText: String?)
    func focusFilterHeader()
    func openCommandPalette()
    func clearSelection()
    func invertSelection()
    func selectAllItems()
    func toggleSelection()
    func startRename()
    func selectItem(_ path: String) async
    func refreshTagGroups() async
    func updateOpenTabsPreferences()
}
