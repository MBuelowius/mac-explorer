// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct FolderLayoutPreferences: Codable, Equatable {
    var layoutMode: FolderLayoutModes
    var sortOption: SortOption
    var sortColumnId: String
    var sortDirection: SortDirection
    var sortDirectoriesAlongsideFiles: Bool
    var sortFilesFirst: Bool
    var groupOption: GroupOption
    var groupColumnId: String
    var groupDirection: SortDirection
    var groupByDateUnit: GroupByDateUnit

    @MainActor init(settings: any ILayoutSettingsService) {
        layoutMode = settings.defaultLayoutMode
        sortOption = settings.defaultSortOption
        sortColumnId = settings.defaultSortColumnId
        sortDirection = settings.defaultDirectorySortDirection
        sortDirectoriesAlongsideFiles = settings.defaultSortDirectoriesAlongsideFiles
        sortFilesFirst = settings.defaultSortFilesFirst
        groupOption = settings.defaultGroupOption
        groupColumnId = settings.defaultGroupColumnId
        groupDirection = settings.defaultDirectoryGroupDirection
        groupByDateUnit = settings.defaultGroupByDateUnit
    }
}

@MainActor
final class LayoutPreferencesManager {
    private let settings: any ILayoutSettingsService

    init(settings: any ILayoutSettingsService) {
        self.settings = settings
    }

    func preferences(for path: String) -> FolderLayoutPreferences {
        if settings.syncFolderPreferencesAcrossDirectories {
            return FolderLayoutPreferences(settings: settings)
        }
        return settings.folderLayoutPreferences[Self.key(for: path)] ?? FolderLayoutPreferences(settings: settings)
    }

    func save(_ preferences: FolderLayoutPreferences, for path: String) {
        guard !settings.syncFolderPreferencesAcrossDirectories else {
            applyAsDefaults(preferences)
            return
        }
        settings.folderLayoutPreferences[Self.key(for: path)] = preferences
    }

    func update(for path: String, _ change: (inout FolderLayoutPreferences) -> Void) {
        var value = preferences(for: path)
        change(&value)
        save(value, for: path)
    }

    func resetAll() {
        settings.folderLayoutPreferences = [:]
        settings.folderViewPreferences = [:]
    }

    private func applyAsDefaults(_ preferences: FolderLayoutPreferences) {
        settings.defaultLayoutMode = preferences.layoutMode
        settings.defaultSortOption = preferences.sortOption
        settings.defaultSortColumnId = preferences.sortColumnId
        settings.defaultDirectorySortDirection = preferences.sortDirection
        settings.defaultSortDirectoriesAlongsideFiles = preferences.sortDirectoriesAlongsideFiles
        settings.defaultSortFilesFirst = preferences.sortFilesFirst
        settings.defaultGroupOption = preferences.groupOption
        settings.defaultGroupColumnId = preferences.groupColumnId
        settings.defaultDirectoryGroupDirection = preferences.groupDirection
        settings.defaultGroupByDateUnit = preferences.groupByDateUnit
    }

    private static func key(for path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }
}
