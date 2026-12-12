// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenAllTaggedAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var tags: any ITagsContext { ioc.getRequiredService(ITagsContext.self) }

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    var label: String { "OpenAllTaggedItems".getLocalizedResource() }

    var description: String { "OpenAllTaggedItemsDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E71D}") }

    var isExecutable: Bool {
        content.shellPage != nil && !tags.taggedItems.isEmpty
    }

    // macOS: WinUI Launcher -> NSWorkspace for tagged files.
    func executeAsync(_ parameter: Any?) async throws {
        let items = tags.taggedItems
        let tabBar = tabs.control
        for item in items where !item.isFolder {
            try OpenItemAction.openFile(item.path)
        }
        for item in items where item.isFolder {
            await tabBar?.addNewTab(item.path, select: false)
        }
    }
}
