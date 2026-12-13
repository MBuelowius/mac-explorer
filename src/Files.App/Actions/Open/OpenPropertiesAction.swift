// Copyright (c) Files Community
// Licensed under the MIT License.

struct OpenPropertiesAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "OpenProperties".getLocalizedResource() }

    var description: String { "OpenPropertiesDescription".getLocalizedResource() }

    var accessKey: String { "O" }

    var automationId: String { "InnerNavigationToolbarPropertiesButton" }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Properties") }

    // macOS: Alt+Enter -> Cmd+I, Finder's Get Info.
    var hotKey: HotKey { HotKey(.i, .ctrl) }

    var isExecutable: Bool {
        content.shellPage != nil && ![.home, .releaseNotes, .settings].contains(content.pageType)
            && (content.pageType != .searchResults || content.hasSelection)
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(FilePropertiesHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(FilePropertiesHelpers.self)
        try await service.openPropertiesWindow(page)
    }
}
