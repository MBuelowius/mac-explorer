// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
final class LayoutViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let userSettingsService: any IUserSettingsService
    private var settings: any ILayoutSettingsService { userSettingsService.layoutSettingsService }
    private let preferences: LayoutPreferencesManager
    private var subscription: AnyCancellable?

    // FileTag combobox indexes (required to hide SyncStatus)
    private let fileTagSortingIndex = 5
    private let fileTagGroupingIndex = 6

    // macOS: the Windows property columns that follow the built-in options, and the Columns toggles for them, are
    // left out (#19): they come from the Windows Property System, which macOS does not have.

    init(userSettingsService: any IUserSettingsService = Ioc.default.getRequiredService(IUserSettingsService.self)) {
        self.userSettingsService = userSettingsService
        preferences = LayoutPreferencesManager(settings: userSettingsService.layoutSettingsService)
        subscription = userSettingsService.layoutSettingsService.propertyChanged.sink { [weak self] key in
            self?.propertyChanged.send(key)
        }
    }

    var syncFolderPreferencesAcrossDirectories: Bool {
        get { settings.syncFolderPreferencesAcrossDirectories }
        set {
            guard newValue != settings.syncFolderPreferencesAcrossDirectories else { return }
            settings.syncFolderPreferencesAcrossDirectories = newValue
            if newValue { preferences.resetAll() }
            if newValue && defaultLayoutMode == .adaptive {
                // Change the default layout to Details, as Adaptive layout is not available when preferences are synced.
                selectedDefaultLayoutModeIndex = 0
                showAdaptiveDisabledTeachingTip = true
            }
        }
    }

    func resetLayoutPreferences() {
        preferences.resetAll()
    }

    var defaultLayoutMode: FolderLayoutModes {
        get { settings.defaultLayoutMode }
        set { if newValue != settings.defaultLayoutMode { settings.defaultLayoutMode = newValue } }
    }

    var selectedDefaultLayoutModeIndex: Int {
        get { defaultLayoutMode.rawValue }
        set { if let mode = FolderLayoutModes(rawValue: newValue) { defaultLayoutMode = mode } }
    }

    // Options past the combobox (sync status, recycle bin and search columns) select nothing, as upstream's do.
    var selectedDefaultSortingIndex: Int {
        get {
            let option = settings.defaultSortOption
            return option == .fileTag ? fileTagSortingIndex : option.rawValue < fileTagSortingIndex ? option.rawValue : -1
        }
        set {
            guard newValue >= 0 else { return }
            settings.defaultSortOption = newValue == fileTagSortingIndex ? .fileTag : SortOption(rawValue: newValue) ?? .name
        }
    }

    var sortInDescendingOrder: Bool {
        get { settings.defaultDirectorySortDirection == .descending }
        set { settings.defaultDirectorySortDirection = newValue ? .descending : .ascending }
    }

    var selectedDefaultSortPriorityIndex: Int {
        get { settings.defaultSortDirectoriesAlongsideFiles ? 2 : settings.defaultSortFilesFirst ? 1 : 0 }
        set {
            switch newValue {
            case 0:
                settings.defaultSortDirectoriesAlongsideFiles = false
                settings.defaultSortFilesFirst = false
            case 1:
                settings.defaultSortDirectoriesAlongsideFiles = false
                settings.defaultSortFilesFirst = true
            case 2:
                settings.defaultSortDirectoriesAlongsideFiles = true
            default:
                break
            }
        }
    }

    var selectedDefaultGroupingIndex: Int {
        get {
            let option = settings.defaultGroupOption
            return option == .fileTag ? fileTagGroupingIndex : option.rawValue < fileTagGroupingIndex ? option.rawValue : -1
        }
        set {
            guard newValue >= 0 else { return }
            settings.defaultGroupOption = newValue == fileTagGroupingIndex ? .fileTag : GroupOption(rawValue: newValue) ?? .none
        }
    }

    var groupInDescendingOrder: Bool {
        get { settings.defaultDirectoryGroupDirection == .descending }
        set { settings.defaultDirectoryGroupDirection = newValue ? .descending : .ascending }
    }

    var selectedDefaultGroupByDateUnitIndex: Int {
        get { settings.defaultGroupByDateUnit.rawValue }
        set { if let unit = GroupByDateUnit(rawValue: newValue) { settings.defaultGroupByDateUnit = unit } }
    }

    var isGroupByDate: Bool {
        switch settings.defaultGroupOption {
        case .dateModified, .dateCreated, .dateDeleted: true
        case .property: settings.defaultGroupColumnId == DetailsLayoutColumnIds.gitLastCommitDate
        default: false
        }
    }

    var isDefaultGrouped: Bool { settings.defaultGroupOption != .none }

    var autoSizeColumnsInDetailsLayout: Bool {
        get { settings.autoSizeColumnsInDetailsLayout }
        set { settings.autoSizeColumnsInDetailsLayout = newValue }
    }

    var showFileTagColumn: Bool {
        get { settings.showFileTagColumn }
        set { settings.showFileTagColumn = newValue }
    }

    var showSizeColumn: Bool {
        get { settings.showSizeColumn }
        set { settings.showSizeColumn = newValue }
    }

    var showTypeColumn: Bool {
        get { settings.showTypeColumn }
        set { settings.showTypeColumn = newValue }
    }

    var showDateCreatedColumn: Bool {
        get { settings.showDateCreatedColumn }
        set { settings.showDateCreatedColumn = newValue }
    }

    var showDateColumn: Bool {
        get { settings.showDateColumn }
        set { settings.showDateColumn = newValue }
    }

    var showAdaptiveDisabledTeachingTip = false { didSet { propertyChanged.send("ShowAdaptiveDisabledTeachingTip") } }
}
