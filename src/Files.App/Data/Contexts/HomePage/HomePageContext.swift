// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesStorage
import Observation

@MainActor
@Observable
final class HomePageContext: IHomePageContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    let homeFolder: any IHomeFolder
    var rightClickedItem: WidgetCardItem? { didSet { propertyChanged.send("rightClickedItem") } }
    // macOS: WinUI FlyoutBase -> AppKit NSMenu supplied by the widget.
    weak var itemContextFlyoutMenu: NSMenu?
    var selectedTaggedItems: [WidgetFileTagCardItem] = [] { didSet { propertyChanged.send("selectedTaggedItems") } }
    var isAnyItemRightClicked: Bool { rightClickedItem != nil }

    init(homeFolder: any IHomeFolder) {
        self.homeFolder = homeFolder
    }
}
