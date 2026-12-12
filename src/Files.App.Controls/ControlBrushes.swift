// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

extension NSAppearance {
    private var filesAppearance: NSAppearance.Name? {
        bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua])
    }

    var filesHighContrast: Bool {
        filesAppearance == .accessibilityHighContrastAqua || filesAppearance == .accessibilityHighContrastDarkAqua
    }

    func filesColor(_ light: UInt32, _ dark: UInt32, contrast: NSColor) -> NSColor {
        // macOS: WinUI HighContrast brush aliases -> AppKit accessibility appearances and semantic colors.
        if filesHighContrast { return contrast }
        return NSColor(argb: filesAppearance == .darkAqua ? dark : light)
    }

    var filesPointerOver: NSColor {
        filesColor(0x09000000, 0x0FFFFFFF, contrast: .selectedContentBackgroundColor)
    }

    var filesPressed: NSColor {
        filesColor(0x06000000, 0x0AFFFFFF, contrast: .selectedContentBackgroundColor)
    }
}


public extension NSColor {
    convenience init(argb: UInt32) {
        self.init(
            srgbRed: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}
