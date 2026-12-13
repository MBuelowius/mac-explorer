// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class FolderEmptyIndicator: NSTextField {
    func update(isSearch: Bool) {
        alignment = .center
        lineBreakMode = .byWordWrapping
        stringValue = (isSearch ? "NoSearchResultsFound" : "EmptyFolder/Text").getLocalizedResource()
    }
}
