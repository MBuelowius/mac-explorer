// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

struct CommandGroups {
    let editTags = CommandGroup(
        name: "EditTags", displayName: "EditTags".getLocalizedResource(),
        description: "EditTagsGroupDescription".getLocalizedResource(),
        glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.TagEdit"),
        accessKey: "", category: .fileSystem, commands: []
    )

    let extract = CommandGroup(
        name: "Extract", displayName: "Extract".getLocalizedResource(),
        description: "ExtractGroupDescription".getLocalizedResource(),
        glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.Zip"),
        accessKey: "Z", category: .archive,
        commands: [.decompressArchive, .decompressArchiveHereSmart, .decompressArchiveHere, .decompressArchiveToChildFolder]
    )

    let newItem = CommandGroup(
        name: "NewItem", displayName: "BaseLayoutContextFlyoutNew.Label".getLocalizedResource(),
        description: "NewItemGroupDescription".getLocalizedResource(),
        glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.New.Item"),
        accessKey: "W", category: .create, commands: [.createFolder, .createFile, .createShortcutFromDialog],
        automationId: "InnerNavigationToolbarNewButton"
    )

    let openWith = CommandGroup(
        name: "OpenWith", displayName: "OpenWith".getLocalizedResource(),
        description: "OpenItemWithApplicationPickerDescription".getLocalizedFormatResource(1),
        glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.OpenWith"),
        accessKey: "O", category: .open, commands: [.openItemWithApplicationPicker]
    )

    let setAs = CommandGroup(
        name: "SetAs", displayName: "SetAsBackgroundFlyout".getLocalizedResource(),
        description: "SetAsGroupDescription".getLocalizedResource(),
        glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.SetWallpaper.16"),
        accessKey: "B", category: .image,
        commands: [.setAsWallpaperBackground, .setAsLockscreenBackground, .setAsAppBackground, .setAsSlideshowBackground]
    )

    var all: [CommandGroup] { [editTags, extract, newItem, openWith, setAs] }
}
