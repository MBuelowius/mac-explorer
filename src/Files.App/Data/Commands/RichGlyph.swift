// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

struct RichGlyph: Equatable {
    static let none = RichGlyph()

    let baseGlyph: String
    let fontFamily: String
    // macOS: WinUI ThemedIcon styles -> resource keys for the AppKit icon renderer.
    let themedIconStyle: String

    init(_ baseGlyph: String = "", fontFamily: String = "", themedIconStyle: String = "") {
        self.baseGlyph = baseGlyph
        self.fontFamily = fontFamily
        self.themedIconStyle = themedIconStyle
    }

    var isNone: Bool { baseGlyph.isEmpty && fontFamily.isEmpty && themedIconStyle.isEmpty }
}

extension RichGlyph {
    // macOS: menu icons come from the toolbar's ThemedIcon-to-SF Symbol map, font glyphs included.
    @MainActor
    func menuImage(appearance: NSAppearance = .currentDrawing()) -> NSImage? {
        let key = themedIconStyle.isEmpty ? baseGlyph : themedIconStyle
        return key.isEmpty ? nil : ToolbarButton.menuImage(forThemedIcon: key, appearance: appearance)
    }
}
