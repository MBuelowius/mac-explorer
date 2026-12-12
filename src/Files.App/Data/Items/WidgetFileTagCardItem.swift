// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

@MainActor
@Observable
final class WidgetFileTagCardItem: WidgetCardItem {
    let isFolder: Bool
    var name: String?
    var icon: NSImage?

    init(path: String, isFolder: Bool, name: String? = nil, icon: NSImage? = nil) {
        self.isFolder = isFolder
        self.name = name
        self.icon = icon
        super.init(path: path)
    }
}
