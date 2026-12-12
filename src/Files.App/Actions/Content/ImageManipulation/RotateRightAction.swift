// Copyright (c) Files Community
// Licensed under the MIT License.

final class RotateRightAction: BaseRotateAction {
    override var label: String { "RotateRight".getLocalizedResource() }

    override var description: String { "RotateRightDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.ImageRotate.CW") }

    override var rotation: Int { 90 }
}
