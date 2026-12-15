// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
enum DialogDisplayHelper {
    static func showDialogAsync(_ title: String, _ message: String, primaryText: String = "OK".getLocalizedResource(),
                                secondaryText: String? = nil) async -> Bool {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = title
        viewModel.subtitleText = message
        viewModel.primaryButtonText = primaryText
        viewModel.secondaryButtonText = secondaryText
        viewModel.dynamicButtons = [.primary, .secondary]
        return await DynamicDialog(viewModel).showAsync() == .primary
    }

    // macOS: ContentDialog's XamlRoot -> a sheet on the active shell window, or an app-modal alert when none is open.
    static func showAsync(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        let window = NSApp.keyWindow.flatMap { $0.isSheet ? $0.sheetParent : $0 }
            ?? Ioc.default.getService(IWindowContext.self)?.window
        guard let window, window.isVisible else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }

    // Adds the buttons in order (the first is the default on Return, the last non-primary one takes Escape) and maps
    // the button pressed to its result.
    static func showAsync(_ alert: NSAlert, buttons: [(title: String, result: DialogResult)]) async -> DialogResult {
        for (title, _) in buttons { alert.addButton(withTitle: title) }
        if buttons.count > 1 { alert.buttons.last?.keyEquivalent = "\u{1b}" }
        let index = await showAsync(alert).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return buttons.indices.contains(index) ? buttons[index].result : .none
    }

    static func hide(_ alert: NSAlert, _ response: NSApplication.ModalResponse = .stop) {
        if let parent = alert.window.sheetParent {
            parent.endSheet(alert.window, returnCode: response)
        } else if NSApp.modalWindow === alert.window {
            NSApp.stopModal(withCode: response)
        }
    }
}
