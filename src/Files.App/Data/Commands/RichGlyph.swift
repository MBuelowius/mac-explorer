// Copyright (c) Files Community
// Licensed under the MIT License.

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
