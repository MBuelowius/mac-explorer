// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenHelpAction: IAction {
    var label: String { "Help".getLocalizedResource() }

    var description: String { "OpenHelpDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var hotKey: HotKey { HotKey(.f1) }

    // macOS: WinUI URI launcher -> NSWorkspace.
    func executeAsync(_ parameter: Any?) async throws {
        let url = URL(string: "https://files.community/docs")!
        guard NSWorkspace.shared.open(url) else { throw CocoaError(.fileReadUnknown) }
    }
}
