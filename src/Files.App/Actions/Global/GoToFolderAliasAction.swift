// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct GoToFolderAliasAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "GoToFolderAlias".getLocalizedResource() }

    var description: String { "GoToFolderAliasDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Shortcut") }

    // macOS: Win32 VkKeyScan -> the at-sign character from the active input source.
    var hotKey: HotKey { HotKey(.atSign) }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.editPath(initialText: "@")
    }
}
