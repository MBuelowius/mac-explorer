// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
class BaseOpenInNewPaneAction: IAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "OpenInNewPane".getLocalizedResource() }
    var description: String { "OpenDirectoryInNewPaneDescription".getLocalizedResource() }
    var glyph: RichGlyph { .none }
    var category: ActionCategory { .dualPane }
    var hotKey: HotKey { .none }
    var isAccessibleGlobally: Bool { true }
    var canOpen: Bool { content.isMultiPaneAvailable && !content.isMultiPaneActive }
    var isExecutable: Bool {
        content.shellPage != nil && content.pageType != .recycleBin && canOpen
            && content.selectedItem?.isFolder == true
    }

    var paths: [String] {
        content.selectedItems.compactMap { ($0 as? any IShortcutItem)?.targetPath ?? $0.itemPath }
    }

    func executeAsync(_ parameter: Any?) async throws {
        for path in paths { content.shellPage?.paneHolder?.openSecondaryPane(path, arrangement: parameter as? ShellPaneArrangement ?? .none) }
    }
}
