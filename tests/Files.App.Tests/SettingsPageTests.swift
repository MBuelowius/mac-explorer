// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Foundation
import Testing
@testable import FilesApp

@MainActor
struct SettingsPageTests {
    private func withHost(_ body: (Ioc, URL) throws -> Void) rethrows {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory), directory)
    }

    @Test func searchMatchesEveryTermAndBuildsTheIndexOnce() {
        var builds = 0
        let viewModel = SettingsPageViewModel {
            builds += 1
            return [
                SettingsSearchResult(pageKind: .generalPage, pageDisplayName: "General", headerText: "Language"),
                SettingsSearchResult(pageKind: .generalPage, pageDisplayName: "General", headerText: "Drives", parentHeaderText: "Widgets"),
                SettingsSearchResult(pageKind: .appearancePage, pageDisplayName: "Appearance", headerText: "Font")
            ]
        }
        viewModel.updateSearchResults("general WIDGETS")
        #expect(viewModel.searchResults.map(\.headerText) == ["Drives"])
        #expect(viewModel.searchResults.first?.displayPath == "General › Widgets")
        #expect(viewModel.isSearchActive && viewModel.searchHeading.contains("general WIDGETS"))
        viewModel.updateSearchResults("nothing")
        #expect(viewModel.hasNoSearchResults)
        viewModel.updateSearchResults("  ")
        #expect(!viewModel.isSearchActive && viewModel.searchResults.isEmpty)
        #expect(builds == 1)
    }

    @Test func indexerReadsCardsAndExpanderItemsButNotHiddenCards() {
        let hidden = SettingsCard(header: "Hidden")
        hidden.isHidden = true
        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("General"),
            SettingsCard(header: "Language"),
            SettingsExpander(header: "Widgets", items: [SettingsCard(header: "Drives"), hidden])
        ])
        var results: [SettingsSearchResult] = []
        SettingsSearchIndexer.walk(page, .generalPage, "General", parentHeader: nil, &results)
        #expect(results.map(\.headerText) == ["Language", "Widgets", "Drives"])
        #expect(results.map(\.parentHeaderText) == [nil, nil, "Widgets"])
    }

    @Test func generalOptionsMapToSettings() {
        withHost { host, _ in
            let viewModel = GeneralViewModel(userSettingsService: host.getRequiredService(IUserSettingsService.self),
                                             formatters: host.getRequiredService(IDateTimeFormatterFactory.self))
            let settings = host.getRequiredService(IGeneralSettingsService.self)
            viewModel.selectedStartupSettingIndex = 2
            #expect(settings.openSpecificPageOnStartup && !settings.continueLastSessionOnStartUp && !settings.openNewTabOnStartup)
            #expect(viewModel.selectedStartupSettingIndex == 2)
            viewModel.selectedShellPaneArrangementType = "Horizontal".getLocalizedResource()
            #expect(settings.shellPaneArrangementOption == .horizontal)
            viewModel.selectedTabScrollDirectionIndex = 1
            #expect(settings.reverseTabScrollDirection)
            viewModel.addPage("Home")
            viewModel.removePage(PageOnStartupViewModel("Home"))
            #expect(settings.tabsOnStartupList == nil)
        }
    }

    @Test func appearanceOptionsMapToSettingsWithoutWritesOnOpen() throws {
        try withHost { host, directory in
            let file = directory.appending(path: "user_settings.json")
            let before = FileManager.default.contents(atPath: file.path)
            let viewModel = AppearanceViewModel(userSettingsService: host.getRequiredService(IUserSettingsService.self),
                                                appThemeModeService: host.getRequiredService(IAppThemeModeService.self),
                                                commandManager: host.getRequiredService(ICommandManager.self))
            #expect(FileManager.default.contents(atPath: file.path) == before)
            #expect(viewModel.selectedAppThemeFontFamilyOption == "Default".getLocalizedResource())
            #expect(viewModel.selectedAppThemeResources == viewModel.appThemeResources[0])

            viewModel.selectedThemeIndex = 2
            #expect(host.getRequiredService(IAppThemeModeService.self).appThemeMode == .dark)
            viewModel.selectedAppThemeResources = viewModel.appThemeResources[1]
            #expect(viewModel.appThemeBackgroundColor == "#32FFB900")

            let custom = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5).argbHexString
            viewModel.appThemeBackgroundColor = custom
            viewModel.appThemeBackgroundColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).argbHexString
            #expect(custom == "#80FF0000")
            #expect(viewModel.appThemeResources.count == AppThemeResourceFactory.appThemeResources.count + 1)
            #expect(viewModel.selectedAppThemeResources.backgroundColor == "#FF0000FF")

            viewModel.selectedImageStretchType = "Fill".getLocalizedResource()
            #expect(host.getRequiredService(IAppearanceSettingsService.self).appThemeBackgroundImageFit == .fill)
            _ = try #require(FileManager.default.contents(atPath: file.path))
        }
    }
}
