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
        let argb = filesAppearance == .darkAqua ? dark : light
        return NSColor(
            srgbRed: CGFloat((argb >> 16) & 255) / 255,
            green: CGFloat((argb >> 8) & 255) / 255,
            blue: CGFloat(argb & 255) / 255,
            alpha: CGFloat((argb >> 24) & 255) / 255
        )
    }

    var filesPointerOver: NSColor {
        filesColor(0x09000000, 0x0FFFFFFF, contrast: .selectedContentBackgroundColor)
    }

    var filesPressed: NSColor {
        filesColor(0x06000000, 0x0AFFFFFF, contrast: .selectedContentBackgroundColor)
    }
}
