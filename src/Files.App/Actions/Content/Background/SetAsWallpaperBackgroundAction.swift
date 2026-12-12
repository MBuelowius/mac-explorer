// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class SetAsWallpaperBackgroundAction: BaseSetAsAction {
    override var label: String { "Desktop".getLocalizedResource() }

    override var description: String { "SetAsWallpaperBackgroundDescription".getLocalizedResource() }

    override var extendedLabel: String { "SetAsBackground".getLocalizedResource() }

    override var accessKey: String { "W" }

    override var glyph: RichGlyph { RichGlyph("\u{E91B}") }

    override var isExecutable: Bool {
        super.isExecutable && content.selectedItem != nil
    }

    // macOS: Windows personalization service -> NSWorkspace.setDesktopImageURL on the active display.
    override func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.selectedItem?.itemPath else { return }
        let window = ioc.getRequiredService(IWindowContext.self).window
        guard let screen = window?.screen ?? NSScreen.main else { throw CocoaError(.featureUnsupported) }
        try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: screen, options: [:])
    }
}
