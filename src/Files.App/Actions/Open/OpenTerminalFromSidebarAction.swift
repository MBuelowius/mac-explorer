// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct OpenTerminalFromSidebarAction: IAction {
    unowned let ioc: Ioc

    private var sidebar: any ISidebarContext { ioc.getRequiredService(ISidebarContext.self) }

    var label: String { "MacOS.OpenTerminal".getLocalizedResource() }

    var description: String { "OpenTerminalDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E756}") }

    var hotKey: HotKey { .none }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        sidebar.rightClickedItem?.path?.hasPrefix("/") == true && sidebar.rightClickedItem?.menuOptions?.isLocationItem == true && sidebar.rightClickedItem?.menuOptions?.showEmptyRecycleBin == false
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let path = sidebar.rightClickedItem?.path else { return }
        try await OpenTerminalAction.openTerminal([path])
    }
}
