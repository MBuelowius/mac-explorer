// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import FilesShared

@MainActor
final class GeneralSettingsService: BaseObservableJsonSettings, IGeneralSettingsService {
    var openSpecificPageOnStartup: Bool {
        get { get(false, key: "OpenSpecificPageOnStartup") }
        set { set(newValue, key: "OpenSpecificPageOnStartup") }
    }

    var openSpecificPageOnStartupPath: String {
        get { get("", key: "OpenSpecificPageOnStartupPath") }
        set { set(newValue, key: "OpenSpecificPageOnStartupPath") }
    }

    var continueLastSessionOnStartUp: Bool {
        get { get(true, key: "ContinueLastSessionOnStartUp") }
        set { set(newValue, key: "ContinueLastSessionOnStartUp") }
    }

    var openNewTabOnStartup: Bool {
        get { get(false, key: "OpenNewTabOnStartup") }
        set { set(newValue, key: "OpenNewTabOnStartup") }
    }

    var openTabInExistingInstance: Bool {
        get { get(true, key: "OpenTabInExistingInstance") }
        set { set(newValue, key: "OpenTabInExistingInstance") }
    }

    var tabsOnStartupList: [String]? {
        get { get(nil, key: "TabsOnStartupList") }
        set { set(newValue, key: "TabsOnStartupList") }
    }

    var lastSessionTabList: [String]? {
        get { get(nil, key: "LastSessionTabList") }
        set { set(newValue, key: "LastSessionTabList") }
    }

    var lastSessionSelectedTabIndex: Int {
        get { get(-1, key: "LastSessionSelectedTabIndex") }
        set { set(newValue, key: "LastSessionSelectedTabIndex") }
    }

    var lastCrashedTabList: [String]? {
        get { get(nil, key: "LastCrashedTabList") }
        set { set(newValue, key: "LastCrashedTabList") }
    }

    var pathHistoryList: [String]? {
        get { get(nil, key: "PathHistoryList") }
        set { set(newValue, key: "PathHistoryList") }
    }

    var previousSearchQueriesList: [String]? {
        get { get(nil, key: "PreviousSearchQueriesList") }
        set { set(newValue, key: "PreviousSearchQueriesList") }
    }

    var previousArchiveExtractionLocations: [String]? {
        get { get(nil, key: "PreviousArchiveExtractionLocations") }
        set { set(newValue, key: "PreviousArchiveExtractionLocations") }
    }

    // macOS: Windows shell Quick Access pins -> the PinnedFolders key in general settings.
    var pinnedFolders: [String] {
        return get(QuickAccessService.defaultPinnedFolders.map(\.path), key: "PinnedFolders")
    }

    func updatePinnedFolders(_ update: (inout [String]) -> Void) throws {
        let key = "PinnedFolders"
        let previous = pinnedFolders
        var updated = previous
        guard jsonSettingsDatabase.update({ settings in
            if let value = settings[key] {
                updated = try jsonSettingsSerializer.deserializeFromElement([String].self, value)
            }
            update(&updated)
            settings[key] = try jsonSettingsSerializer.serializeToElement(updated)
        }) else { throw CocoaError(.fileWriteUnknown) }
        if updated != previous {
            raiseOnSettingChangedEvent(SettingChangedEventArgs(settingName: key, newValue: updated))
            onSharedSettingChanged(key)
        }
    }

    var dateTimeFormat: DateTimeFormats {
        get { get(.application, key: "DateTimeFormat") }
        set { set(newValue, key: "DateTimeFormat") }
    }

    var alwaysOpenDualPaneInNewTab: Bool {
        get { get(false, key: "AlwaysOpenDualPaneInNewTab") }
        set { set(newValue, key: "AlwaysOpenDualPaneInNewTab") }
    }

    var alwaysSwitchToNewlyOpenedTab: Bool {
        get { get(false, key: "AlwaysSwitchToNewlyOpenedTab") }
        set { set(newValue, key: "AlwaysSwitchToNewlyOpenedTab") }
    }

    var reverseTabScrollDirection: Bool {
        get { get(false, key: "ReverseTabScrollDirection") }
        set { set(newValue, key: "ReverseTabScrollDirection") }
    }

    var showQuickAccessWidget: Bool {
        get { get(true, key: "ShowQuickAccessWidget") }
        set { set(newValue, key: "ShowQuickAccessWidget") }
    }

    var showRecentFilesWidget: Bool {
        get { get(true, key: "ShowRecentFilesWidget") }
        set { set(newValue, key: "ShowRecentFilesWidget") }
    }

    var showDrivesWidget: Bool {
        get { get(true, key: "ShowDrivesWidget") }
        set { set(newValue, key: "ShowDrivesWidget") }
    }

    var showNetworkLocationsWidget: Bool {
        get { get(true, key: "ShowNetworkLocationsWidget") }
        set { set(newValue, key: "ShowNetworkLocationsWidget") }
    }

    var showFileTagsWidget: Bool {
        get { get(false, key: "ShowFileTagsWidget") }
        set { set(newValue, key: "ShowFileTagsWidget") }
    }

    var foldersWidgetExpanded: Bool {
        get { get(true, key: "FoldersWidgetExpanded") }
        set { set(newValue, key: "FoldersWidgetExpanded") }
    }

    var recentFilesWidgetExpanded: Bool {
        get { get(true, key: "RecentFilesWidgetExpanded") }
        set { set(newValue, key: "RecentFilesWidgetExpanded") }
    }

    var drivesWidgetExpanded: Bool {
        get { get(true, key: "DrivesWidgetExpanded") }
        set { set(newValue, key: "DrivesWidgetExpanded") }
    }

    var networkLocationsWidgetExpanded: Bool {
        get { get(false, key: "NetworkLocationsWidgetExpanded") }
        set { set(newValue, key: "NetworkLocationsWidgetExpanded") }
    }

    var fileTagsWidgetExpanded: Bool {
        get { get(true, key: "FileTagsWidgetExpanded") }
        set { set(newValue, key: "FileTagsWidgetExpanded") }
    }

    var showPinnedSection: Bool {
        get { get(true, key: "ShowPinnedSection") }
        set { set(newValue, key: "ShowPinnedSection") }
    }

    // macOS: visibility of Windows Libraries -> retained in JSON for compatibility.
    var showLibrarySection: Bool {
        get { get(false, key: "ShowLibrarySection") }
        set { set(newValue, key: "ShowLibrarySection") }
    }

    var showDrivesSection: Bool {
        get { get(true, key: "ShowDrivesSection") }
        set { set(newValue, key: "ShowDrivesSection") }
    }

    var showCloudDrivesSection: Bool {
        get { get(true, key: "ShowCloudDrivesSection") }
        set { set(newValue, key: "ShowCloudDrivesSection") }
    }

    var showNetworkSection: Bool {
        get { get(true, key: "ShowNetworkSection") }
        set { set(newValue, key: "ShowNetworkSection") }
    }

    // macOS: visibility of Windows Subsystem for Linux -> retained in JSON for compatibility.
    var showWslSection: Bool {
        get { get(true, key: "ShowWslSection") }
        set { set(newValue, key: "ShowWslSection") }
    }

    var showFileTagsSection: Bool {
        get { get(true, key: "ShowFileTagsSection") }
        set { set(newValue, key: "ShowFileTagsSection") }
    }

    var isPinnedSectionExpanded: Bool {
        get { get(true, key: "IsPinnedSectionExpanded") }
        set { set(newValue, key: "IsPinnedSectionExpanded") }
    }

    // macOS: expansion of Windows Libraries -> retained in JSON for compatibility.
    var isLibrarySectionExpanded: Bool {
        get { get(false, key: "IsLibrarySectionExpanded") }
        set { set(newValue, key: "IsLibrarySectionExpanded") }
    }

    var isDriveSectionExpanded: Bool {
        get { get(true, key: "IsDriveSectionExpanded") }
        set { set(newValue, key: "IsDriveSectionExpanded") }
    }

    var isCloudDriveSectionExpanded: Bool {
        get { get(true, key: "IsCloudDriveSectionExpanded") }
        set { set(newValue, key: "IsCloudDriveSectionExpanded") }
    }

    var isNetworkSectionExpanded: Bool {
        get { get(false, key: "IsNetworkSectionExpanded") }
        set { set(newValue, key: "IsNetworkSectionExpanded") }
    }

    // macOS: expansion of Windows Subsystem for Linux -> retained in JSON for compatibility.
    var isWslSectionExpanded: Bool {
        get { get(false, key: "IsWslSectionExpanded") }
        set { set(newValue, key: "IsWslSectionExpanded") }
    }

    var isFileTagsSectionExpanded: Bool {
        get { get(false, key: "IsFileTagsSectionExpanded") }
        set { set(newValue, key: "IsFileTagsSectionExpanded") }
    }

    var showPinToSideBar: Bool {
        get { get(true, key: "ShowPinToSideBar") }
        set { set(newValue, key: "ShowPinToSideBar") }
    }

    // macOS: the Windows Start Menu pin action -> retained in JSON for compatibility.
    var showPinToStart: Bool {
        get { get(true, key: "ShowPinToStart") }
        set { set(newValue, key: "ShowPinToStart") }
    }

    var showEditTagsMenu: Bool {
        get { get(true, key: "ShowEditTagsMenu") }
        set { set(newValue, key: "ShowEditTagsMenu") }
    }

    var showCompressionOptions: Bool {
        get { get(true, key: "ShowCompressionOptions") }
        set { set(newValue, key: "ShowCompressionOptions") }
    }

    var showFlattenOptions: Bool {
        get { get(false, key: "ShowFlattenOptions") }
        set { set(newValue, key: "ShowFlattenOptions") }
    }

    // macOS: the Windows Shell Send To menu -> retained in JSON for compatibility.
    var showSendToMenu: Bool {
        get { get(true, key: "ShowSendToMenu") }
        set { set(newValue, key: "ShowSendToMenu") }
    }

    var showOpenInNewTab: Bool {
        get { get(true, key: "ShowOpenInNewTab") }
        set { set(newValue, key: "ShowOpenInNewTab") }
    }

    var showOpenInNewWindow: Bool {
        get { get(true, key: "ShowOpenInNewWindow") }
        set { set(newValue, key: "ShowOpenInNewWindow") }
    }

    var showOpenInNewPane: Bool {
        get { get(true, key: "ShowOpenInNewPane") }
        set { set(newValue, key: "ShowOpenInNewPane") }
    }

    var showOpenTerminal: Bool {
        get { get(true, key: "ShowOpenTerminal") }
        set { set(newValue, key: "ShowOpenTerminal") }
    }

    var showCopyPath: Bool {
        get { get(true, key: "ShowCopyPath") }
        set { set(newValue, key: "ShowCopyPath") }
    }

    var showCreateFolderWithSelection: Bool {
        get { get(true, key: "ShowCreateFolderWithSelection") }
        set { set(newValue, key: "ShowCreateFolderWithSelection") }
    }

    // macOS: creation of NTFS alternate data streams -> retained in JSON for compatibility.
    var showCreateAlternateDataStream: Bool {
        get { get(false, key: "ShowCreateAlternateDataStream") }
        set { set(newValue, key: "ShowCreateAlternateDataStream") }
    }

    var showCreateShortcut: Bool {
        get { get(true, key: "ShowCreateShortcut") }
        set { set(newValue, key: "ShowCreateShortcut") }
    }

    var closeToBackground: Bool {
        get { get(BackgroundSettings.closeToBackgroundDefault, key: BackgroundSettings.closeToBackgroundKey) }
        set { set(newValue, key: BackgroundSettings.closeToBackgroundKey) }
    }

    var enableNaturalLanguageSearch: Bool {
        get { get(true, key: "EnableNaturalLanguageSearch") }
        set { set(newValue, key: "EnableNaturalLanguageSearch") }
    }

    // macOS: the Windows tray icon -> retained in JSON for compatibility.
    var showSystemTrayIcon: Bool {
        get { get(BackgroundSettings.showSystemTrayIconDefault, key: BackgroundSettings.showSystemTrayIconKey) }
        set { set(newValue, key: BackgroundSettings.showSystemTrayIconKey) }
    }

    var conflictsResolveOption: FileNameConflictResolveOptionType {
        get { get(.generateNewName, key: "ConflictsResolveOption") }
        set { set(newValue, key: "ConflictsResolveOption") }
    }

    var archiveFormatsOption: ArchiveFormats {
        get { get(.zip, key: "ArchiveFormatsOption") }
        set { set(newValue, key: "ArchiveFormatsOption") }
    }

    var archiveCompressionLevelsOption: ArchiveCompressionLevels {
        get { get(.normal, key: "ArchiveCompressionLevelsOption") }
        set { set(newValue, key: "ArchiveCompressionLevelsOption") }
    }

    var archiveSplittingSizesOption: ArchiveSplittingSizes {
        get { get(.none, key: "ArchiveSplittingSizesOption") }
        set { set(newValue, key: "ArchiveSplittingSizesOption") }
    }

    var archiveDictionarySizesOption: ArchiveDictionarySizes {
        get { get(.auto, key: "ArchiveDictionarySizesOption") }
        set { set(newValue, key: "ArchiveDictionarySizesOption") }
    }

    var archiveWordSizesOption: ArchiveWordSizes {
        get { get(.auto, key: "ArchiveWordSizesOption") }
        set { set(newValue, key: "ArchiveWordSizesOption") }
    }

    var showHashesDictionary: [String: Bool]? {
        get { get(nil, key: "ShowHashesDictionary") }
        set { set(newValue, key: "ShowHashesDictionary") }
    }

    var userId: String {
        get {
            if let id: String = get(nil, key: "UserId") { return id }
            let id = UUID().uuidString.lowercased()
            set(id, key: "UserId")
            return id
        }
        set { set(newValue, key: "UserId") }
    }

    var shellPaneArrangementOption: ShellPaneArrangement {
        get { get(.vertical, key: "ShellPaneArrangementOption") }
        set { set(newValue, key: "ShellPaneArrangementOption") }
    }

    var showShelfPane: Bool {
        get { get(false, key: "ShowShelfPane") }
        set { set(newValue, key: "ShowShelfPane") }
    }

    var showFilterHeader: Bool {
        get { get(false, key: "ShowFilterHeader") }
        set { set(newValue, key: "ShowFilterHeader") }
    }

    var enableThumbnailCache: Bool {
        get { get(true, key: "EnableThumbnailCache") }
        set { set(newValue, key: "EnableThumbnailCache") }
    }

    var enableSmoothScrolling: Bool {
        get { get(true, key: "EnableSmoothScrolling") }
        set { set(newValue, key: "EnableSmoothScrolling") }
    }

    var thumbnailCacheSizeLimit: Double {
        get { get(512, key: "ThumbnailCacheSizeLimit") }
        set { set(newValue, key: "ThumbnailCacheSizeLimit") }
    }
}
