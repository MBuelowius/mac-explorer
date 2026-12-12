// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

@MainActor
@Observable
final class GroupedHeaderViewModel {
    var key: String?
    var initialized = false
    var sortIndexOverride = 0
    var text = ""
    var subtext: String?
    var countText: String?
    var showCountTextBelow = false
    var imageSource: NSImage?
    var icon: String?
}
