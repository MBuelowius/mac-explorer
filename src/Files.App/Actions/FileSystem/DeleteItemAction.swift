// Copyright (c) Files Community
// Licensed under the MIT License.

final class DeleteItemAction: BaseDeleteAction {
    override var label: String { "Delete".getLocalizedResource() }

    override var description: String { "DeleteItemDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "D" }

    override var automationId: String { "InnerNavigationToolbarDeleteButton" }

    override var category: ActionCategory { .fileSystem }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Delete") }

    override var hotKey: HotKey { HotKey(.back, .ctrl) }

    override var secondHotKey: HotKey { .none }
}
