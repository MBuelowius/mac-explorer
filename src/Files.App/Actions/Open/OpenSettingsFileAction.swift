// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

struct OpenSettingsFileAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "EditSettingsFile".getLocalizedResource() }

    var description: String { "EditSettingsFileDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E8DA}") }

    var hotKey: HotKey { HotKey(.oemComma, .ctrlShift) }

    var isExecutable: Bool {
        window.settingsFileURL != nil
    }

    // macOS: ms-appdata settings URI -> the local settings file opened with NSWorkspace.
    func executeAsync(_ parameter: Any?) async throws {
        guard let url = window.settingsFileURL else { return }
        guard NSWorkspace.shared.open(url) else { throw CocoaError(.fileNoSuchFile) }
    }
}
