// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
enum SettingsSearchIndexer {
    static let pageDisplayNames: [(SettingsPageKind, String)] = [
        (.generalPage, "General"), (.appearancePage, "Appearance"), (.layoutPage, "Layout"),
        (.foldersPage, "FilesAndFolders"), (.actionsPage, "Actions"), (.tagsPage, "FileTags"),
        (.devToolsPage, "DevTools"), (.advancedPage, "Advanced"), (.aboutPage, "About")
    ]

    // Pages register once in SettingsPage.pages; the index builds each one off screen and reads its card headers.
    static func buildIndex() -> [SettingsSearchResult] {
        var results: [SettingsSearchResult] = []
        for (kind, name) in pageDisplayNames {
            guard let page = SettingsPage.pages[kind]?() else { continue }
            walk(page, kind, name.getLocalizedResource(), parentHeader: nil, &results)
        }
        return results
    }

    static func walk(_ node: NSView, _ kind: SettingsPageKind, _ pageName: String, parentHeader: String?,
                     _ results: inout [SettingsSearchResult]) {
        // macOS: a Collapsed card is still walked upstream; a hidden view here is never shown, so it is not a result.
        guard !node.isHidden else { return }
        switch node {
        case let expander as SettingsExpander where !expander.header.trimmingCharacters(in: .whitespaces).isEmpty:
            results.append(.init(pageKind: kind, pageDisplayName: pageName, headerText: expander.header))
            for item in expander.items { walk(item, kind, pageName, parentHeader: expander.header, &results) }
        case let card as SettingsCard where !card.header.trimmingCharacters(in: .whitespaces).isEmpty:
            results.append(.init(pageKind: kind, pageDisplayName: pageName, headerText: card.header, parentHeaderText: parentHeader))
        default:
            for child in node.subviews { walk(child, kind, pageName, parentHeader: parentHeader, &results) }
        }
    }
}
