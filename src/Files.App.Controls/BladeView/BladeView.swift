// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

import AppKit

// macOS: WinUI BladeView's horizontal ItemsRepeater -> an AppKit stack of folder columns.
public final class BladeView: NSStackView {
    public override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .horizontal
        alignment = .height
        distribution = .fill
        spacing = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
