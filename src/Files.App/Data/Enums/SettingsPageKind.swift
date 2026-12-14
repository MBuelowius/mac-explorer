// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

// Raw values are the upstream enum names, which OpenSettingsAction passes as the item to select.
enum SettingsPageKind: String, CaseIterable {
    case generalPage = "GeneralPage"
    case appearancePage = "AppearancePage"
    case layoutPage = "LayoutPage"
    case foldersPage = "FoldersPage"
    case actionsPage = "ActionsPage"
    case tagsPage = "TagsPage"
    case devToolsPage = "DevToolsPage"
    case advancedPage = "AdvancedPage"
    case aboutPage = "AboutPage"
}
