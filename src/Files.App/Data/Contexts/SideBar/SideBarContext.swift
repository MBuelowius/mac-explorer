// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
@Observable
final class SidebarContext: ISidebarContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let quickAccess: any IQuickAccessService
    @ObservationIgnored private var pinnedChanges: AnyCancellable?

    var rightClickedItem: (any INavigationControlItem)? { didSet { propertyChanged.send("rightClickedItem") } }
    var canToggleSidebar = true { didSet { propertyChanged.send("canToggleSidebar") } }
    var isItemRightClicked: Bool { rightClickedItem != nil }
    var isPinnedFolderItem: Bool {
        guard rightClickedItem?.section == .pinned, let path = rightClickedItem?.path else { return false }
        return quickAccess.isItemPinned(path)
    }
    var openDriveItem: DriveItem? { rightClickedItem as? DriveItem }

    init(quickAccess: any IQuickAccessService) {
        self.quickAccess = quickAccess
        pinnedChanges = quickAccess.pinnedFoldersChanged.sink { [weak self] _ in
            self?.propertyChanged.send("isPinnedFolderItem")
        }
    }
}
