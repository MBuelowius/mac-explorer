// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenFileLocationAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "OpenFileLocation".getLocalizedResource() }

    var description: String { "OpenFileLocationDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E8DA}") }

    var isExecutable: Bool {
        content.shellPage != nil && content.selectedItem is any IShortcutItem
    }

    // macOS: WinUI navigation arguments with selected paths -> shell navigation and selection.
    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let path = (content.selectedItem as? any IShortcutItem)?.targetPath else { return }
        page.navigateToPath(URL(fileURLWithPath: path).deletingLastPathComponent().path)
        await page.selectItem(path)
    }
}
