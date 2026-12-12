// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

@MainActor
@Observable
class LocationItem: ExpandableSidebarItemBase, INavigationControlItem {
    var icon: NSImage?
    var iconData: Data?
    var text: String
    var path: String?
    var itemType: NavigationControlItemType { .location }
    var isDefaultLocation = false
    var selectsOnInvoked = true
    var isHidden = false
    var isInvalid = false
    var section: SectionType
    var menuOptions: ContextMenuOptions?
    var isHeader = false
    var toolTip: String?

    var children: BulkConcurrentObservableCollection<any INavigationControlItem>? {
        isExpandableFolder || !childItems.items.isEmpty ? childItems : nil
    }

    // macOS: WinUI ImageIconSource -> an AppKit image.
    var iconElement: NSImage? { icon }

    init(text: String = "", path: String? = nil, section: SectionType = .home) {
        self.text = text
        self.path = path
        self.section = section
        super.init()
        isExpandableFolder = path?.hasPrefix("/") == true
    }

    static func createSubfolder(_ entry: SubfolderEntry, sharedIcon: NSImage? = nil) -> LocationItem {
        let item = LocationItem(text: entry.name, path: entry.path)
        item.isHidden = entry.isHidden
        item.hasUnrealizedChildren = entry.hasSubfolders
        item.icon = sharedIcon
        item.menuOptions = ContextMenuOptions(isLocationItem: true, showProperties: true)
        return item
    }
}
