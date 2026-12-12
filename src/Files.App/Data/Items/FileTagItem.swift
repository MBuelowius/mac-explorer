// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

@MainActor
@Observable
final class FileTagItem: INavigationControlItem {
    var text: String
    var path: String?
    var section: SectionType = .fileTag
    var menuOptions: ContextMenuOptions?
    var itemType: NavigationControlItemType { .fileTag }
    var fileTag: TagViewModel?
    var children: BulkConcurrentObservableCollection<any INavigationControlItem>? { nil }
    var toolTip: String? { nil }
    var isExpanded: Bool {
        get { false }
        set {}
    }

    // macOS: the WinUI filled tag PathIconSource -> the AppKit tag symbol.
    var iconElement: NSImage? { NSImage(systemSymbolName: "tag.fill", accessibilityDescription: text) }

    init(text: String, path: String? = nil, fileTag: TagViewModel? = nil) {
        self.text = text
        self.path = path
        self.fileTag = fileTag
    }
}
