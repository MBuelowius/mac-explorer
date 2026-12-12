// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class DetailsLayoutColumnItem {
    var normalMaxLength = 800.0
    var userCollapsed = false
    var isResizable = true
    var isHidden = false
    var normalMinLength = 50.0
    var userLength = 200.0

    // macOS: WinUI GridLength and Visibility -> AppKit point widths and visible state.
    var userLengthPixels: Double {
        get { userLength }
        set { userLength = newValue }
    }
    var visibility: Bool { !userCollapsed && !isHidden }
    var minLength: Double { visibility ? normalMinLength : 0 }
    var maxLength: Double { visibility ? normalMaxLength : 0 }
    var length: Double { visibility ? userLength : 0 }
    var lengthPixels: Double { length }
    var lengthIncludingGridSplitter: Double { visibility ? userLength + (isResizable ? 12 : 0) : 0 }
    var lengthIncludingGridSplitterPixels: Double { lengthIncludingGridSplitter }

    func hide() { isHidden = true }
    func show() { isHidden = false }

    func update(_ other: DetailsLayoutColumnItem) {
        normalMaxLength = other.normalMaxLength
        userCollapsed = other.userCollapsed
        isResizable = other.isResizable
        isHidden = other.isHidden
        normalMinLength = other.normalMinLength
        userLength = other.userLength
    }
}
