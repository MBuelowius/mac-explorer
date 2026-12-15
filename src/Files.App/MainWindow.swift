// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import QuickLookUI

@MainActor
final class MainWindow: NSWindow {
    let mainPage: MainPage

    init(initialPath: String?, restoreSession: Bool, restoredState: MainPageViewModel.RestorableState? = nil) {
        mainPage = MainPage(viewModel: MainPageViewModel(), initialPath: initialPath, restoreSession: restoreSession, restoredState: restoredState)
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
        // macOS: SolidBackgroundFillColorBase -> the semantic window background, which follows Increase Contrast.
        backgroundColor = .windowBackgroundColor
        // macOS: upstream's 40 px title-bar row -> an empty unified-compact toolbar, which makes the title bar 40 pt
        // tall and centres the traffic lights on the tab strip in it.
        let toolbar = NSToolbar(identifier: "MainWindow")
        toolbar.allowsDisplayModeCustomization = false
        self.toolbar = toolbar
        toolbarStyle = .unifiedCompact
        titlebarSeparatorStyle = .none
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(fullScreenWillChange(_:)), name: name, object: self)
        }
        isReleasedWhenClosed = false
        contentView = mainPage
        center()
        identifier = NSUserInterfaceItemIdentifier("MainWindow")
        restorationClass = App.self
    }

    // macOS: full screen pins the toolbar as an opaque bar over the tab strip; hidden there, the strip stays at the top
    // and the traffic lights reveal with the menu bar, as without a toolbar.
    @objc private func fullScreenWillChange(_ notification: Notification) {
        toolbar?.isVisible = notification.name == NSWindow.willExitFullScreenNotification
    }

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        mainPage.encodeSession(with: coder)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard !(firstResponder is NSTextView) else { return false }
        // macOS: Ctrl+1 through Ctrl+9 tab selection -> Cmd+1 through Cmd+9 in the active window.
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command,
           let key = event.charactersIgnoringModifiers, let number = Int(key), (1...9).contains(number),
           mainPage.selectNumberedTab(number) {
            return true
        }
        // Ctrl+Space toggles media playback in the info pane, as upstream's shell page handles it before the list.
        if modifiers == .control, event.charactersIgnoringModifiers == " ", mainPage.toggleMediaPlayback() { return true }
        return executeHotKey(event)
    }

    override func sendEvent(_ event: NSEvent) {
        let ordinaryKey = event.type == .keyDown && event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        if !(firstResponder is NSTextView), (ordinaryKey || event.type == .otherMouseDown), executeHotKey(event) { return }
        super.sendEvent(event)
    }

    private func executeHotKey(_ event: NSEvent) -> Bool {
        guard let hotKey = HotKeyHelpers.hotKey(for: event) else { return false }
        let command = Ioc.default.getRequiredService(ICommandManager.self)[hotKey]
        guard command.isAccessibleGlobally, command.isExecutable else { return false }
        App.execute(command, in: self)
        return true
    }

    // macOS: WinUI command handling inside the file view -> responder-chain actions when a text editor has no target.
    @objc func undo(_ sender: Any?) { execute(.undo) }
    @objc func redo(_ sender: Any?) { execute(.redo) }
    @objc func cut(_ sender: Any?) { execute(.cutItem) }
    @objc func copy(_ sender: Any?) { execute(.copyItem) }
    @objc func paste(_ sender: Any?) { execute(.pasteItem) }
    override func selectAll(_ sender: Any?) { execute(.selectAll) }

    private func execute(_ code: CommandCodes) {
        App.execute(Ioc.default.getRequiredService(IModifiableCommandManager.self)[code], in: self)
    }

    // macOS: QLPreviewPanel looks for its controller in the key window's responder chain; the window is in it for every layout.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { previewPopup != nil }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { previewPopup?.beginControl(panel, from: self) }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { previewPopup?.endControl(panel) }
    private var previewPopup: PreviewPopupService? { Ioc.default.getService(IPreviewPopupService.self) as? PreviewPopupService }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let code: CommandCodes?
        switch menuItem.action {
        case #selector(undo(_:)): code = .undo
        case #selector(redo(_:)): code = .redo
        case #selector(cut(_:)): code = .cutItem
        case #selector(copy(_:)): code = .copyItem
        case #selector(paste(_:)): code = .pasteItem
        case #selector(selectAll(_:)): code = .selectAll
        default: code = nil
        }
        guard let code else { return super.validateMenuItem(menuItem) }
        return Ioc.default.getRequiredService(IModifiableCommandManager.self)[code].isExecutable
    }
}
