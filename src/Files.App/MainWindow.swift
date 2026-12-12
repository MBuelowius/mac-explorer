// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class MainWindow: NSWindow {
    private let mainPage = MainPage(viewModel: MainPageViewModel())

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        // macOS: ExtendsContentIntoTitleBar and Windows caption buttons -> full-size content and the native leading traffic lights.
        title = "MacOS.ApplicationName".getLocalizedResource()
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        tabbingMode = .disallowed
        minSize = NSSize(width: 416, height: 316)
        backgroundColor = App.brush("SolidBackgroundFillColorBaseBrush")
        isReleasedWhenClosed = false
        contentView = mainPage
        center()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // macOS: Ctrl+1 through Ctrl+9 tab selection -> Cmd+1 through Cmd+9 in the active window.
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command,
           let key = event.charactersIgnoringModifiers,
           let number = Int(key),
           (1...9).contains(number) {
            mainPage.navigateToNumberedTabKeyboardAccelerator(number)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
