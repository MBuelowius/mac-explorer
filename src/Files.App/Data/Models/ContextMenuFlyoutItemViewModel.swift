// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
indirect enum ContextMenuFlyoutItemViewModel {
    case command(any IRichCommand)
    case submenu(String, [Self], glyph: RichGlyph = .none)
    case separator
    // macOS: upstream builds FileTagsContextMenu in the toolbar; here the selection's tag toggles expand in place.
    case fileTags
}
