// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct ShareItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Share".getLocalizedResource() }

    var description: String { "ShareItemDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var accessKey: String { "H" }

    var automationId: String { "InnerNavigationToolbarShareButton" }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Share") }

    var isExecutable: Bool {
        ![.recycleBin, .home, .ftp, .zipFolder, .none].contains(content.pageType)
            && content.hasSelection
            && content.selectedItems.allSatisfy { $0.itemPath?.hasPrefix("/") == true && MacOSShareItemHelpers.isItemShareable($0) }
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(ShareItemHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(ShareItemHelpers.self)
        try await service.shareItemsAsync(content.selectedItems, in: page, from: parameter as? NSView)
    }
}
