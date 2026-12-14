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
