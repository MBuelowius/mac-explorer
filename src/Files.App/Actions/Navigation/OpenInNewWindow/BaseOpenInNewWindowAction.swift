// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class BaseOpenInNewWindowAction: IAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "OpenInNewWindow".getLocalizedResource() }
    var description: String { "OpenInNewWindowDescription".getLocalizedResource() }
    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.OpenInWindow") }
    var category: ActionCategory { .navigation }
    var hotKey: HotKey { HotKey(.enter, .ctrlAlt) }
    var isAccessibleGlobally: Bool { true }
    var canOpen: Bool { window.canOpenNewWindow }
    var isExecutable: Bool {
        content.shellPage != nil && content.pageType != .recycleBin && canOpen
            && content.hasSelection && content.selectedItems.count <= 5 && content.selectedItems.allSatisfy(\.isFolder)
    }

    var paths: [String] {
        content.selectedItems.compactMap { ($0 as? any IShortcutItem)?.targetPath ?? $0.itemPath }
    }

    // macOS: WinUI custom-protocol window launch -> the AppKit shell window factory.
    func executeAsync(_ parameter: Any?) async throws {
        for path in paths { await window.openNewWindow(path) }
    }
}
