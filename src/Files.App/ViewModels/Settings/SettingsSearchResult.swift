// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct SettingsSearchResult {
    let pageKind: SettingsPageKind
    let pageDisplayName: String
    let headerText: String
    let parentHeaderText: String?
    let displayPath: String
    let haystack: String

    init(pageKind: SettingsPageKind, pageDisplayName: String, headerText: String, parentHeaderText: String? = nil) {
        self.pageKind = pageKind
        self.pageDisplayName = pageDisplayName
        self.headerText = headerText
        self.parentHeaderText = parentHeaderText
        displayPath = parentHeaderText.map { "\(pageDisplayName) › \($0)" } ?? pageDisplayName
        haystack = parentHeaderText.map { "\(pageDisplayName) \($0) \(headerText)" } ?? "\(pageDisplayName) \(headerText)"
    }
}
