// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

struct OpenLogFileAction: IAction {
    var label: String { "OpenLogFile".getLocalizedResource() }

    var description: String { "OpenLogFileDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    // macOS: Cmd+. is also Cancel, but sheets and dialogs are key and take it first.
    var hotKey: HotKey { HotKey(.oemPeriod, .ctrl) }

    // macOS: Windows debug log file -> Console for the app’s unified log.
    func executeAsync(_ parameter: Any?) async throws {
        guard let console = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Console") else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try await NSWorkspace.shared.openApplication(at: console, configuration: NSWorkspace.OpenConfiguration())
    }
}
