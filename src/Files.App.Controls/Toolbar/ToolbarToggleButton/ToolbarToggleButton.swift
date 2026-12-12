// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class ToolbarToggleButton: ToolbarButton {
    public override init(label: String = "", themedIcon: String? = nil) {
        super.init(label: label, themedIcon: themedIcon)
        setButtonType(.pushOnPushOff)
        isToggleStyle = true
        setAccessibilityRole(.checkBox)
    }
}
