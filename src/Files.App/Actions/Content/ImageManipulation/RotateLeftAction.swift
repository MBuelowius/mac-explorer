// Copyright (c) Files Community
// Licensed under the MIT License.

final class RotateLeftAction: BaseRotateAction {
    override var label: String { "RotateLeft".getLocalizedResource() }

    override var description: String { "RotateLeftDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.ImageRotate.ACW") }

    override var rotation: Int { -90 }
}
