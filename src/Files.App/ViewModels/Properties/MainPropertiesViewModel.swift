// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

@MainActor
final class MainPropertiesViewModel {
    let navigationItems: [PropertiesNavigationItem]
    private(set) var selectedNavigationItem: PropertiesNavigationItem
    // macOS: the WinUI Frame and its back stack -> the pages this window has shown, the current one last.
    private(set) var pages: [BasePropertiesPage] = []
    var pageChanged: (() -> Void)?
    private let parameter: PropertiesPageNavigationParameter

    var currentPage: BasePropertiesPage? { pages.last }
    var canGoBack: Bool { pages.count > 1 }

    init(parameter: PropertiesPageNavigationParameter) {
        self.parameter = parameter
        navigationItems = PropertiesNavigationItemsFactory.initialize(parameter.parameter)
        selectedNavigationItem = navigationItems.first { $0.itemType == .general } ?? navigationItems[0]
    }

    func select(_ item: PropertiesNavigationItem) {
        selectedNavigationItem = item
        navigateToPage(item)
    }

    func navigateToPage(_ item: PropertiesNavigationItem) {
        let page: BasePropertiesPage = switch item.itemType {
        case .details: Properties.DetailsPage(parameter)
        case .hashes: Properties.HashesPage(parameter)
        case .customization: Properties.CustomizationPage(parameter)
        case .shortcut: Properties.ShortcutPage(parameter)
        case .security: Properties.SecurityPage(parameter)
        case .signatures: Properties.SignaturesPage(parameter)
        default: Properties.GeneralPage(parameter)
        }
        pages.forEach { $0.dispose() }
        pages = []
        push(page)
    }

    func push(_ page: BasePropertiesPage) {
        page.navigate = { [weak self] in self?.push($0) }
        pages.append(page)
        pageChanged?()
    }

    func doBackwardNavigation() {
        guard canGoBack else { return }
        pages.removeLast().dispose()
        pageChanged?()
    }

    // Saves the shown page only, as upstream does.
    func saveChangedPropertiesAsync() async {
        if await currentPage?.saveChangesAsync() ?? true { cancelChangedProperties() }
    }

    func cancelChangedProperties() {
        parameter.window?.close()
    }

    func dispose() {
        pages.forEach { $0.dispose() }
    }
}

struct PropertiesNavigationItem {
    let itemType: PropertiesNavigationViewItemType
    let text: String
    let iconStyle: String

    // macOS: Fluent ThemedIcons -> the SF Symbols mapped for the same ThemedIcon key.
    var symbolName: String { ToolbarButton.systemSymbolName(forThemedIcon: iconStyle) ?? "info.circle" }
}
