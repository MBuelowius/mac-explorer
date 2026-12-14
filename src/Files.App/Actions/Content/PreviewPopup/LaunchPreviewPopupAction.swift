// Copyright (c) Files Community
// Licensed under the MIT License.

struct LaunchPreviewPopupAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "LaunchPreviewPopup".getLocalizedResource() }

    var description: String { "LaunchPreviewPopupDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var hotKey: HotKey { HotKey(.space) }

    // macOS: Quick Look previews the whole selection like Finder; upstream requires exactly one selected item.
    var isExecutable: Bool {
        content.hasSelection && content.selectedItems.allSatisfy { $0.itemPath != nil }
            && content.shellPage?.isRenamingItem == false
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IPreviewPopupService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.selectedItems.first?.itemPath else { return }
        let service = try ioc.getCommandService(IPreviewPopupService.self)
        try await service.togglePreviewPopupAsync(path)
    }
}
