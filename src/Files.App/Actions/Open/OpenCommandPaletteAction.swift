// Copyright (c) Files Community
// Licensed under the MIT License.

struct OpenCommandPaletteAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "CommandPalette".getLocalizedResource() }

    var description: String { "OpenCommandPaletteDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var hotKey: HotKey { HotKey(.p, .ctrlShift) }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.openCommandPalette()
    }
}
