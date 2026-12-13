// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
final class LocationUnavailableIndicator: NSStackView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")

    convenience init() {
        self.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = 8
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        message.alignment = .center
        message.textColor = App.brush("TextFillColorSecondaryBrush")
        icon.contentTintColor = message.textColor
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        [icon, title, message].forEach(addArrangedSubview)
    }

    func update(_ error: Error) {
        let nsError = error as NSError
        let denied = nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError
        let key = denied ? "AccessDenied" : "FolderNotFoundDialogTitle"
        title.stringValue = key.getLocalizedResource()
        message.stringValue = (denied ? "AccessDeniedToFolder" : "FolderNotFoundDialogText").getLocalizedResource()
        // macOS: unavailable-location Fluent glyph -> an AppKit symbol.
        icon.image = NSImage(systemSymbolName: denied ? "lock" : "folder.badge.questionmark", accessibilityDescription: nil)
    }
}
