// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
public protocol ISidebarItemModel: AnyObject {
    var children: [any ISidebarItemModel]? { get }
    var isExpanded: Bool { get set }
    var path: String? { get }
    var hasUnrealizedChildren: Bool { get }
    var isLeafWithChildren: Bool { get }
    var canReorder: Bool { get }
}

public extension ISidebarItemModel {
    var children: [any ISidebarItemModel]? { nil }
    var path: String? { nil }
    var hasUnrealizedChildren: Bool { false }
    var isLeafWithChildren: Bool { false }
    var canReorder: Bool { false }
}

@MainActor
public protocol ISidebarItemPresentationModel: ISidebarItemModel {
    var text: String { get }
    var toolTip: String? { get }
    var iconElement: NSView? { get }
    var itemDecorator: NSView? { get }
    var contentOpacity: CGFloat { get }
}

public extension ISidebarItemPresentationModel {
    var toolTip: String? { path ?? text }
    var iconElement: NSView? { nil }
    var itemDecorator: NSView? { nil }
    var contentOpacity: CGFloat { 1 }
}

extension ISidebarItemModel {
    var isGroupHeader: Bool {
        (children != nil || hasUnrealizedChildren) && !isLeafWithChildren
    }
}
