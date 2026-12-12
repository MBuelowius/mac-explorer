// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
enum SidebarSectionIcons {
    // macOS: WinUI ms-appx asset qualifiers -> bundled PNGs selected for the AppKit appearance.
    static func image(for section: SectionType, appearance: NSAppearance) -> NSImage? {
        let asset: String
        switch section {
        case .home: asset = "Home"
        case .pinned: asset = "Pinned"
        case .drives: asset = "Drives"
        case .cloudDrives: asset = "CloudDrives"
        case .network: asset = "Network"
        case .fileTag: asset = "Tags"
        }
        let suffix: String
        switch appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua]) {
        case .accessibilityHighContrastAqua: suffix = "-White"
        case .accessibilityHighContrastDarkAqua: suffix = "-Black"
        default: suffix = ""
        }
        guard let url = Bundle.module.url(forResource: asset + suffix, withExtension: "png", subdirectory: "SidebarSections"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
