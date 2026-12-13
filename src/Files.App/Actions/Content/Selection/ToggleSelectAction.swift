// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleSelectAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "ToggleSelect".getLocalizedResource() }

    var description: String { "ToggleSelectDescription".getLocalizedResource() }

    var category: ActionCategory { .selection }

    // macOS: Cmd+Space opens Spotlight and Cmd+Option+Space the Finder search window, so Option and Shift are added.
    var hotKey: HotKey { HotKey(.space, .ctrlAltShift) }

    var isExecutable: Bool {
        content.shellPage?.canToggleSelection == true
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.toggleSelection()
    }
}
