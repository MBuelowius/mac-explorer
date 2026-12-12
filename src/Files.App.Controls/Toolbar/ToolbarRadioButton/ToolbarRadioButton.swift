// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class ToolbarRadioButton: ToolbarButton {
    public override init(label: String = "", themedIcon: String? = nil) {
        super.init(label: label, themedIcon: themedIcon)
        isToggleStyle = true
        setButtonType(.radio)
        setAccessibilityRole(.radioButton)
    }
}
