// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct OpenTerminalFromHomeAction: IAction {
    unowned let ioc: Ioc

    private var home: any IHomePageContext { ioc.getRequiredService(IHomePageContext.self) }

    var label: String { "MacOS.OpenTerminal".getLocalizedResource() }

    var description: String { "OpenTerminalDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E756}") }

    var hotKey: HotKey { .none }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        home.rightClickedItem?.path?.hasPrefix("/") == true && (home.rightClickedItem as? WidgetFileTagCardItem)?.isFolder != false
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = home.rightClickedItem?.path else { return }
        try await OpenTerminalAction.openTerminal([path])
    }
}
