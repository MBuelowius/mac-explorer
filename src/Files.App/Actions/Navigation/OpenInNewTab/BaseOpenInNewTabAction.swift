// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class BaseOpenInNewTabAction: IAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "OpenInNewTab".getLocalizedResource() }
    var description: String { "OpenDirectoryInNewTabDescription".getLocalizedResource() }
    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.OpenInTab") }
    var category: ActionCategory { .navigation }
    var hotKey: HotKey { .none }
    var isAccessibleGlobally: Bool { true }
    var canOpen: Bool { tabs.control != nil }
    var isExecutable: Bool {
        content.shellPage != nil && content.pageType != .recycleBin && canOpen
            && content.hasSelection && content.selectedItems.count <= 5 && content.selectedItems.allSatisfy(\.isFolder)
    }

    var paths: [String] {
        content.selectedItems.compactMap { ($0 as? any IShortcutItem)?.targetPath ?? $0.itemPath }
    }

    // macOS: WinUI dispatcher and tab creation -> the AppKit tab controller.
    func executeAsync(_ parameter: Any?) async throws {
        for path in paths { await tabs.control?.addNewTab(path, select: false) }
    }
}
