// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

@MainActor
protocol ISidebarContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var rightClickedItem: (any INavigationControlItem)? { get set }
    var canToggleSidebar: Bool { get set }
    var isItemRightClicked: Bool { get }
    var isPinnedFolderItem: Bool { get }
    var openDriveItem: DriveItem? { get }
}
