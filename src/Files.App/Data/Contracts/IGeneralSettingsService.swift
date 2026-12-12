// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol IGeneralSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var openSpecificPageOnStartup: Bool { get set }
    var openSpecificPageOnStartupPath: String { get set }
    var continueLastSessionOnStartUp: Bool { get set }
    var openNewTabOnStartup: Bool { get set }
    var openTabInExistingInstance: Bool { get set }
    var tabsOnStartupList: [String]? { get set }
    var lastSessionTabList: [String]? { get set }
    var lastSessionSelectedTabIndex: Int { get set }
    var lastCrashedTabList: [String]? { get set }
    var pathHistoryList: [String]? { get set }
    var previousSearchQueriesList: [String]? { get set }
    var previousArchiveExtractionLocations: [String]? { get set }
    var pinnedFolders: [String] { get }
    func updatePinnedFolders(_ update: (inout [String]) -> Void) throws
    var dateTimeFormat: DateTimeFormats { get set }
    var alwaysOpenDualPaneInNewTab: Bool { get set }
    var alwaysSwitchToNewlyOpenedTab: Bool { get set }
    var reverseTabScrollDirection: Bool { get set }
    var showQuickAccessWidget: Bool { get set }
    var showRecentFilesWidget: Bool { get set }
    var showDrivesWidget: Bool { get set }
    var showNetworkLocationsWidget: Bool { get set }
    var showFileTagsWidget: Bool { get set }
    var foldersWidgetExpanded: Bool { get set }
    var recentFilesWidgetExpanded: Bool { get set }
    var drivesWidgetExpanded: Bool { get set }
    var networkLocationsWidgetExpanded: Bool { get set }
    var fileTagsWidgetExpanded: Bool { get set }
    var showPinnedSection: Bool { get set }
    var showLibrarySection: Bool { get set }
    var showDrivesSection: Bool { get set }
    var showCloudDrivesSection: Bool { get set }
    var showNetworkSection: Bool { get set }
    var showWslSection: Bool { get set }
    var showFileTagsSection: Bool { get set }
    var isPinnedSectionExpanded: Bool { get set }
    var isLibrarySectionExpanded: Bool { get set }
    var isDriveSectionExpanded: Bool { get set }
    var isCloudDriveSectionExpanded: Bool { get set }
    var isNetworkSectionExpanded: Bool { get set }
    var isWslSectionExpanded: Bool { get set }
    var isFileTagsSectionExpanded: Bool { get set }
    var showEditTagsMenu: Bool { get set }
    var showPinToSideBar: Bool { get set }
    var showPinToStart: Bool { get set }
    var showOpenInNewTab: Bool { get set }
    var showOpenInNewWindow: Bool { get set }
    var showOpenInNewPane: Bool { get set }
    var showOpenTerminal: Bool { get set }
    var showCopyPath: Bool { get set }
    var showCreateAlternateDataStream: Bool { get set }
    var showCreateShortcut: Bool { get set }
    var showCreateFolderWithSelection: Bool { get set }
    var showCompressionOptions: Bool { get set }
    var showFlattenOptions: Bool { get set }
    var showSendToMenu: Bool { get set }
    var closeToBackground: Bool { get set }
    var enableNaturalLanguageSearch: Bool { get set }
    var showSystemTrayIcon: Bool { get set }
    var conflictsResolveOption: FileNameConflictResolveOptionType { get set }
    var archiveFormatsOption: ArchiveFormats { get set }
    var archiveCompressionLevelsOption: ArchiveCompressionLevels { get set }
    var archiveSplittingSizesOption: ArchiveSplittingSizes { get set }
    var archiveDictionarySizesOption: ArchiveDictionarySizes { get set }
    var archiveWordSizesOption: ArchiveWordSizes { get set }
    var showHashesDictionary: [String: Bool]? { get set }
    var userId: String { get set }
    var shellPaneArrangementOption: ShellPaneArrangement { get set }
    var showShelfPane: Bool { get set }
    var showFilterHeader: Bool { get set }
    var enableThumbnailCache: Bool { get set }
    var thumbnailCacheSizeLimit: Double { get set }
    var enableSmoothScrolling: Bool { get set }
}
