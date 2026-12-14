// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine
import FilesAppControls

@MainActor
final class SettingsPageViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private(set) var navigationItems: [SettingsNavigationItem] = []
    private(set) var searchResults: [SettingsSearchResult] = []
    private(set) var selectedPage = SettingsPageKind.generalPage { didSet { propertyChanged.send("SelectedPage") } }
    private(set) var searchQuery = "" { didSet { propertyChanged.send("SearchQuery") } }
    private var searchIndex: [SettingsSearchResult]?
    private let buildIndex: @MainActor () -> [SettingsSearchResult]

    var isSearchActive: Bool { !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty }
    var hasNoSearchResults: Bool { isSearchActive && searchResults.isEmpty }
    var searchHeading: String { isSearchActive ? "SearchResultsFor".getLocalizedFormatResource(searchQuery) : "" }

    init(buildIndex: @escaping @MainActor () -> [SettingsSearchResult] = SettingsSearchIndexer.buildIndex) {
        self.buildIndex = buildIndex
        navigationItems = [
            Self.createNavigationItem(.generalPage, "SettingsItemGeneral", "General", "App.ThemedIcons.Settings.General"),
            Self.createNavigationItem(.appearancePage, "SettingsItemAppearance", "Appearance", "App.ThemedIcons.Settings.Appearance"),
            Self.createNavigationItem(.layoutPage, "SettingsItemLayout", "Layout", "App.ThemedIcons.Settings.Layout"),
            Self.createNavigationItem(.foldersPage, "SettingsItemFolders", "FilesAndFolders", "App.ThemedIcons.Settings.FilesFolders"),
            Self.createNavigationItem(.actionsPage, "SettingsItemActions", "Actions", "App.ThemedIcons.Settings.KeyboardActions"),
            Self.createNavigationItem(.tagsPage, "SettingsItemTags", "FileTags", "App.ThemedIcons.Settings.Tags"),
            Self.createNavigationItem(.devToolsPage, "SettingsItemDevTools", "DevTools", "App.ThemedIcons.Settings.DevTools"),
            Self.createNavigationItem(.advancedPage, "SettingsItemAdvanced", "Advanced", "App.ThemedIcons.Settings.Advanced"),
            Self.createNavigationItem(.aboutPage, "SettingsItemAbout", "About", "App.ThemedIcons.Info")
        ]
        setSelectedPage(.generalPage)
    }

    func setSelectedPage(_ pageKind: SettingsPageKind) {
        selectedPage = pageKind
        for item in navigationItems {
            item.icon.isFilled = item.pageKind == pageKind
            item.icon.iconType = .outline
        }
    }

    func updateSearchResults(_ query: String?) {
        guard let query, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            clearSearch()
            return
        }
        if searchIndex == nil { searchIndex = buildIndex() }
        let terms = query.split(separator: " ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        searchResults = (searchIndex ?? []).filter { entry in terms.allSatisfy { entry.haystack.localizedCaseInsensitiveContains($0) } }
        searchQuery = query
    }

    func clearSearch() {
        searchResults = []
        searchQuery = ""
    }

    private static func createNavigationItem(_ pageKind: SettingsPageKind, _ automationId: String, _ text: String,
                                             _ iconStyleKey: String) -> SettingsNavigationItem {
        let iconElement = ThemedIcon(style: iconStyleKey)
        iconElement.iconType = .outline
        return SettingsNavigationItem(pageKind: pageKind, automationId: automationId,
                                      text: text.getLocalizedResource(), icon: iconElement)
    }
}

@MainActor
final class SettingsNavigationItem: ISidebarItemPresentationModel {
    let pageKind: SettingsPageKind
    let automationId: String
    let text: String
    let icon: ThemedIcon
    var isExpanded = false

    var toolTip: String? { nil }
    var iconElement: NSView? { icon }

    init(pageKind: SettingsPageKind, automationId: String, text: String, icon: ThemedIcon) {
        self.pageKind = pageKind
        self.automationId = automationId
        self.text = text
        self.icon = icon
    }
}
