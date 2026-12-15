// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import FilesStorage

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
        if let failure = error as? FTPDirectory.Failure {
            let needsCredentials = failure == .authenticationRequired
            title.stringValue = (needsCredentials ? "PasswordRequired" : "MacOS.FTPFolderUnavailable").getLocalizedResource()
            switch failure {
            case .authenticationRequired:
                message.stringValue = "PasswordRequiredMessage".getLocalizedResource()
            case .listingTooLarge:
                message.stringValue = CocoaError(.fileReadTooLarge).localizedDescription
            case .unreadableListing:
                message.stringValue = "MacOS.FTPUnreadableListing".getLocalizedResource()
            case .unavailable:
                message.stringValue = "FolderNotFoundDialogText".getLocalizedResource()
            case .connectionFailed:
                message.stringValue = URLError(.cannotConnectToHost).localizedDescription
            }
            icon.image = NSImage(systemSymbolName: needsCredentials ? "lock" : "exclamationmark.triangle", accessibilityDescription: nil)
            return
        }
        let nsError = error as NSError
        let denied = nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError
        let key = denied ? "AccessDenied" : "FolderNotFoundDialogTitle"
        title.stringValue = key.getLocalizedResource()
        message.stringValue = (denied ? "AccessDeniedToFolder" : "FolderNotFoundDialogText").getLocalizedResource()
        // macOS: unavailable-location Fluent glyph -> an AppKit symbol.
        icon.image = NSImage(systemSymbolName: denied ? "lock" : "folder.badge.questionmark", accessibilityDescription: nil)
    }
}
