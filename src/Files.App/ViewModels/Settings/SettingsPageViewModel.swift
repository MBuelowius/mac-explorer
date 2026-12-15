// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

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
            Self.createNavigationItem(.generalPage, "SettingsItemGeneral", "General", "gearshape"),
            Self.createNavigationItem(.appearancePage, "SettingsItemAppearance", "Appearance", "paintbrush"),
            Self.createNavigationItem(.layoutPage, "SettingsItemLayout", "Layout", "rectangle.split.3x1"),
            Self.createNavigationItem(.foldersPage, "SettingsItemFolders", "FilesAndFolders", "folder"),
            Self.createNavigationItem(.actionsPage, "SettingsItemActions", "Actions", "keyboard"),
            Self.createNavigationItem(.tagsPage, "SettingsItemTags", "FileTags", "tag"),
            Self.createNavigationItem(.devToolsPage, "SettingsItemDevTools", "DevTools", "hammer"),
            Self.createNavigationItem(.advancedPage, "SettingsItemAdvanced", "Advanced", "wrench.and.screwdriver"),
            Self.createNavigationItem(.aboutPage, "SettingsItemAbout", "About", "info.circle")
        ]
        setSelectedPage(.generalPage)
    }

    func setSelectedPage(_ pageKind: SettingsPageKind) {
        selectedPage = pageKind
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

    // macOS: the ThemedIcon page icons, filled while selected -> SF Symbols in a source list, which shows the selection.
    private static func createNavigationItem(_ pageKind: SettingsPageKind, _ automationId: String, _ text: String,
                                             _ symbolName: String) -> SettingsNavigationItem {
        SettingsNavigationItem(pageKind: pageKind, automationId: automationId, text: text.getLocalizedResource(),
                               icon: NSImage(systemSymbolName: symbolName, accessibilityDescription: nil))
    }
}

@MainActor
final class SettingsNavigationItem {
    let pageKind: SettingsPageKind
    let automationId: String
    let text: String
    let icon: NSImage?

    init(pageKind: SettingsPageKind, automationId: String, text: String, icon: NSImage?) {
        self.pageKind = pageKind
        self.automationId = automationId
        self.text = text
        self.icon = icon
    }
}
