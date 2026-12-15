// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct LayoutFoldersSettingsTests {
    private func withHost(_ body: (Ioc) throws -> Void) rethrows {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory))
    }

    @Test func layoutTagIndexesAndAdaptiveSync() {
        withHost { ioc in
            let service = ioc.getRequiredService(IUserSettingsService.self)
            let layout = service.layoutSettingsService
            let viewModel = LayoutViewModel(userSettingsService: service)
            viewModel.selectedDefaultSortingIndex = 5
            viewModel.selectedDefaultGroupingIndex = 6
            #expect(layout.defaultSortOption == .fileTag && layout.defaultGroupOption == .fileTag)
            #expect(viewModel.selectedDefaultSortingIndex == 5 && viewModel.selectedDefaultGroupingIndex == 6)
            layout.defaultSortOption = .syncStatus
            #expect(viewModel.selectedDefaultSortingIndex == -1)

            viewModel.selectedDefaultLayoutModeIndex = FolderLayoutModes.adaptive.rawValue
            viewModel.syncFolderPreferencesAcrossDirectories = true
            #expect(layout.defaultLayoutMode == .detailsView && viewModel.showAdaptiveDisabledTeachingTip)
        }
    }

    @Test func folderLayoutPreferencesRoundTripAndSyncAcrossPaths() {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstIoc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = firstIoc.getRequiredService(ILayoutSettingsService.self)
        let globalColumnOrder = settings.columnOrder
        let globalShowSizeColumn = settings.showSizeColumn
        let globalNameColumnWidth = settings.nameColumnWidth
        let globalGridSize = settings.gridViewSize
        let preferences = LayoutPreferencesManager(settings: settings)
        let first = "/tmp/layouts/../layouts/Photos"
        let second = "/tmp/layouts/Documents"
        var firstValue = FolderLayoutPreferences(settings: settings)
        firstValue.layoutMode = .gridView
        firstValue.sortOption = .dateModified
        firstValue.sortDirection = .descending
        firstValue.groupOption = .fileType
        firstValue.sortFilesFirst = true
        preferences.save(firstValue, for: first)
        var secondValue = FolderLayoutPreferences(settings: settings)
        secondValue.layoutMode = .listView
        secondValue.sortOption = .size
        secondValue.groupOption = .dateModified
        secondValue.groupDirection = .descending
        secondValue.sortDirectoriesAlongsideFiles = true
        preferences.save(secondValue, for: second)

        let secondIoc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let reloadedSettings = secondIoc.getRequiredService(ILayoutSettingsService.self)
        let reloadedPreferences = LayoutPreferencesManager(settings: reloadedSettings)
        #expect(reloadedPreferences.preferences(for: "/tmp/layouts/Photos") == firstValue)
        #expect(reloadedPreferences.preferences(for: second) == secondValue)
        #expect(reloadedSettings.columnOrder == globalColumnOrder)
        #expect(reloadedSettings.showSizeColumn == globalShowSizeColumn)
        #expect(reloadedSettings.nameColumnWidth == globalNameColumnWidth)
        #expect(reloadedSettings.gridViewSize == globalGridSize)

        let viewModel = LayoutViewModel(userSettingsService: secondIoc.getRequiredService(IUserSettingsService.self))
        viewModel.syncFolderPreferencesAcrossDirectories = true
        #expect(reloadedSettings.folderLayoutPreferences.isEmpty)
        #expect(reloadedPreferences.preferences(for: first).layoutMode == .detailsView)
        #expect(reloadedPreferences.preferences(for: first) == reloadedPreferences.preferences(for: second))

        reloadedPreferences.update(for: first) {
            $0.layoutMode = .listView
            $0.sortOption = .size
        }
        #expect(reloadedPreferences.preferences(for: first) == reloadedPreferences.preferences(for: second))
        viewModel.syncFolderPreferencesAcrossDirectories = false
        reloadedPreferences.update(for: first) { $0.layoutMode = .detailsView }
        viewModel.resetLayoutPreferences()
        #expect(reloadedSettings.folderLayoutPreferences.isEmpty)
        #expect(reloadedPreferences.preferences(for: first).layoutMode == .listView)
        #expect(reloadedPreferences.preferences(for: second).layoutMode == .listView)
        #expect(reloadedSettings.columnOrder == globalColumnOrder)
        #expect(reloadedSettings.showSizeColumn == globalShowSizeColumn)
        #expect(reloadedSettings.nameColumnWidth == globalNameColumnWidth)
        #expect(reloadedSettings.gridViewSize == globalGridSize)
    }

    @Test func aliasNamesAreCaseInsensitiveAndIgnoreTheEditedAlias() {
        withHost { ioc in
            let viewModel = FolderAliasesViewModel(foldersSettingsService: ioc.getRequiredService(IFoldersSettingsService.self))
            let docs = FolderAliasItem(name: "Docs", path: "/tmp")
            viewModel.add(docs)
            #expect(viewModel.isNameInUse("DOCS", nil))
            #expect(!viewModel.isNameInUse("docs", docs))
        }
    }

    @Test func columnCustomizationKeepsNameAndRestoresDefaults() {
        let ids = DetailsLayoutColumnIds.self
        let viewModel = ColumnCustomizationViewModel(
            shownColumns: [ids.icon, ids.name, ids.size], availableColumns: [ids.size, ids.dateModified, ids.status],
            defaultColumns: [ids.name, ids.dateModified], getDisplayName: { $0 }, sortColumnId: ids.name,
            sortDirection: .ascending, title: "")
        #expect(viewModel.shownColumns.map(\.id) == [ids.name, ids.size])
        let name = viewModel.shownColumns[0]
        viewModel.remove(name)
        #expect(viewModel.shownColumns.count == 2)

        // General holds Name, Size and Date modified; Status is grouped under Storage.
        #expect(viewModel.items.count == 2)
        viewModel.searchQuery = "status"
        let status = viewModel.items.first { $0.id == ids.status }!
        viewModel.activate(status)
        viewModel.move(viewModel.shownColumns[2], -2)
        #expect(viewModel.shownColumns.map(\.id) == [ids.status, ids.name, ids.size])

        viewModel.shownColumns[2].sortDirectionIndex = 1
        var result: ColumnCustomizationResult?
        viewModel.saved = { result = $0 }
        viewModel.save()
        #expect(result?.sortColumnId == ids.size && result?.sortDirection == .descending)

        viewModel.restoreDefaults()
        #expect(viewModel.shownColumns.map(\.id) == [ids.name, ids.dateModified])
    }

    @Test func pickerListsTheFirstChoiceFirstAndSelectsByActivation() {
        let ids = DetailsLayoutColumnIds.self
        let none = LayoutPropertyChoice(displayName: "None", builtInOption: 0, propertyId: "")
        let size = LayoutPropertyChoice(displayName: "Size", builtInOption: 4, propertyId: "", columnId: ids.size)
        let status = LayoutPropertyChoice(displayName: "Status", builtInOption: 6, propertyId: ids.status)
        let viewModel = LayoutPropertyPickerViewModel(title: "", description: "", searchPlaceholder: "", choices: [size, status],
                                                      selectedChoice: none, firstChoice: none)
        #expect(viewModel.items.map(\.displayName) == ["None", "General", "Storage"])

        viewModel.searchQuery = "stat"
        #expect(viewModel.items.map(\.displayName) == ["None", "Storage", "Status"])
        var chosen: LayoutPropertyChoice?
        viewModel.selected = { chosen = $0 }
        viewModel.activate(viewModel.items[2])
        viewModel.select()
        #expect(chosen === status && !viewModel.items[0].isSelected)
    }
}
