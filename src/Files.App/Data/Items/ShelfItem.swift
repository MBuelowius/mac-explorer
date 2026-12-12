// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

@MainActor
@Observable
final class ShelfItem {
    var icon: NSImage?
    var name: String?
    let path: String

    init(path: String, name: String? = nil, icon: NSImage? = nil) {
        self.path = path
        self.name = name
        self.icon = icon
    }
}
