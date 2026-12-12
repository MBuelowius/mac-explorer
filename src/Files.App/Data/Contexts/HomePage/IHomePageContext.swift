// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine
import FilesStorage

@MainActor
protocol IHomePageContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var rightClickedItem: WidgetCardItem? { get set }
    var itemContextFlyoutMenu: NSMenu? { get set }
    var selectedTaggedItems: [WidgetFileTagCardItem] { get set }
    var isAnyItemRightClicked: Bool { get }
    var homeFolder: any IHomeFolder { get }
}
