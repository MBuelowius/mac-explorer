// Copyright (c) Files Community
// Licensed under the MIT License.

struct LaunchPreviewPopupAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "LaunchPreviewPopup".getLocalizedResource() }

    var description: String { "LaunchPreviewPopupDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var hotKey: HotKey { HotKey(.space) }

    var isExecutable: Bool {
        content.selectedItem?.itemPath != nil && content.shellPage?.isRenamingItem == false
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IPreviewPopupService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.selectedItem?.itemPath else { return }
        let service = try ioc.getCommandService(IPreviewPopupService.self)
        try await service.togglePreviewPopupAsync(path)
    }
}
