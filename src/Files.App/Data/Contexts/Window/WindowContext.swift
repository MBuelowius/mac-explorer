// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import Observation

@MainActor
@Observable
final class WindowContext: IWindowContext {
    let settingsFileURL: URL?
    var openNewWindowHandler: (@MainActor (String?) async -> Void)? { didSet { propertyChanged.send("canOpenNewWindow") } }
    var canOpenNewWindow: Bool { openNewWindowHandler != nil }
    var openTabInNewWindowHandler: (@MainActor (String, NSPoint) -> Bool)?
    let propertyChanged = PassthroughSubject<String, Never>()

    // macOS: WinUI AppWindow presenter -> the AppKit window's level and full-screen style mask.
    weak var window: NSWindow? {
        didSet {
            observeWindow()
            propertyChanged.send("")
        }
    }

    private(set) var isCompactOverlay = false
    private(set) var isFullScreen = false
    var isRunningAsAdmin: Bool { geteuid() == 0 }
    var canDragAndDrop: Bool { true }
    var canShowDialog: Bool { window?.attachedSheet == nil && NSApp?.modalWindow == nil }

    @ObservationIgnored private var windowChanges: Set<AnyCancellable> = []

    init(settingsFileURL: URL? = nil) {
        self.settingsFileURL = settingsFileURL
    }

    func openNewWindow(_ path: String?) async {
        await openNewWindowHandler?(path)
    }

    func setCompactOverlay(_ enabled: Bool) {
        guard let window else { return }
        window.level = enabled ? .floating : .normal
        updateWindowState()
    }

    func toggleFullScreen() {
        window?.toggleFullScreen(nil)
    }

    private func observeWindow() {
        windowChanges.removeAll()
        if let window {
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didEndSheetNotification, NSWindow.willBeginSheetNotification] {
                NotificationCenter.default.publisher(for: name, object: window).sink { [weak self] _ in
                    self?.updateWindowState()
                    self?.propertyChanged.send("canShowDialog")
                }.store(in: &windowChanges)
            }
        }
        updateWindowState()
    }

    private func updateWindowState() {
        isCompactOverlay = window?.level == .floating
        isFullScreen = window?.styleMask.contains(.fullScreen) == true
        propertyChanged.send("windowState")
    }
}
