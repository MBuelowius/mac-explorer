// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class DynamicDialogViewModel {
    var additionalData: Any?

    // macOS: a XAML element -> the NSView placed as the alert's accessory view.
    var displayControl: NSView?

    var titleText: String?
    var subtitleText: String?
    var primaryButtonText: String?
    var secondaryButtonText: String?
    var closeButtonText: String?

    // Removing a button from this set hides it, as upstream's setter clears its text.
    var dynamicButtons: DynamicDialogButtons = [.primary, .secondary, .cancel] {
        didSet {
            if dynamicButtons.contains(.none) || !dynamicButtons.contains(.primary) { primaryButtonText = nil }
            if dynamicButtons.contains(.none) || !dynamicButtons.contains(.secondary) { secondaryButtonText = nil }
            if dynamicButtons.contains(.none) || !dynamicButtons.contains(.cancel) { closeButtonText = nil }
        }
    }

    var dynamicButtonsEnabled: DynamicDialogButtons = [.primary, .secondary, .cancel] {
        didSet { buttonsEnabledChanged?() }
    }

    var dynamicResult: DynamicDialogResult = .cancel
    var hideDialog: (() -> Void)?
    var buttonsEnabledChanged: (() -> Void)?

    var primaryButtonAction: (DynamicDialogViewModel) -> Void = { $0.hide() }
    var secondaryButtonAction: (DynamicDialogViewModel) -> Void = { $0.hide() }
    var closeButtonAction: (DynamicDialogViewModel) -> Void = { $0.hide() }
    var displayControlOnLoaded: ((DynamicDialogViewModel) -> Void)?

    func hide() { hideDialog?() }

    func primaryButtonCommand() {
        dynamicResult = .primary
        primaryButtonAction(self)
    }

    func secondaryButtonCommand() {
        dynamicResult = .secondary
        secondaryButtonAction(self)
    }

    func closeButtonCommand() {
        dynamicResult = .cancel
        closeButtonAction(self)
    }
}
