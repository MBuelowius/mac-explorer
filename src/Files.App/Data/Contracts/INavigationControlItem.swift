// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

enum NavigationControlItemType {
    case drive, location, fileTag
}

enum SectionType {
    case home, pinned, drives, cloudDrives, network, fileTag
}

struct ContextMenuOptions {
    var isTagsHeader = false
    var showHideSection = false
    var isLocationItem = false
    var showUnpinItem = false
    var showProperties = false
    var showEmptyRecycleBin = false
    var showEjectDevice = false
}

@MainActor
protocol INavigationControlItem: AnyObject {
    var text: String { get }
    var path: String? { get }
    var section: SectionType { get }
    var itemType: NavigationControlItemType { get }
    var menuOptions: ContextMenuOptions? { get }
    var children: BulkConcurrentObservableCollection<any INavigationControlItem>? { get }
    var iconElement: NSImage? { get }
    var toolTip: String? { get }
    var isExpanded: Bool { get set }
    func compareTo(_ other: any INavigationControlItem) -> ComparisonResult
}

extension INavigationControlItem {
    var canReorder: Bool { section == .pinned }

    func compareTo(_ other: any INavigationControlItem) -> ComparisonResult {
        text.localizedStandardCompare(other.text)
    }

    func getRequiredPath() throws -> String {
        guard let path else { throw CocoaError(.fileReadInvalidFileName) }
        return path
    }
}
