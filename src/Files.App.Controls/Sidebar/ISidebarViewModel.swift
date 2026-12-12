// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public struct ItemInvokedEventArgs {
    public let item: any ISidebarItemModel
    public let pointerEvent: NSEvent?
}

public struct ItemContextInvokedArgs {
    public let item: (any ISidebarItemModel)?
    public let position: NSPoint
}

public struct ItemDragOverEventArgs {
    public let dropTarget: any ISidebarItemModel
    public let droppedItem: NSPasteboard
    public let dropPosition: SidebarItemDropPosition
    public let rawEvent: any NSDraggingInfo
}

public typealias ItemDroppedEventArgs = ItemDragOverEventArgs
