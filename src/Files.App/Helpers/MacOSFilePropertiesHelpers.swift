// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// Represents a helper class that helps users open and handle item properties window
// macOS: WinUI windows are cached and reused to avoid an access violation (#12057); AppKit windows close normally,
// so each request opens a new window and the open ones are only kept alive here.
@MainActor
final class MacOSFilePropertiesHelpers: NSObject, FilePropertiesHelpers, NSWindowDelegate {
    private var windows: Set<NSWindow> = []

    func openPropertiesWindow(_ associatedInstance: any IShellPage) async throws {
        let selected = associatedInstance.selectedItems
        let item: Any
        if !selected.isEmpty {
            item = selected.count == 1 ? selected[0] : selected
        } else {
            guard let folder = associatedInstance.folder else { return }
            let drives = Ioc.default.getService(DrivesViewModel.self)?.drives ?? []
            item = drives.first { $0.id == folder.itemPath } ?? folder
        }
        openPropertiesWindow(item, associatedInstance, defaultPage: .general)
    }

    func openPropertiesWindow(_ item: Any, _ associatedInstance: any IShellPage, defaultPage: PropertiesNavigationViewItemType = .general) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Properties".getLocalizedResource()
        // macOS: the window subtitle names the item, so several properties windows stay apart in the Window menu.
        window.subtitle = Self.subtitle(item)
        window.contentMinSize = NSSize(width: 520, height: 400)
        let parameter = PropertiesPageNavigationParameter(parameter: item, appInstance: associatedInstance, window: window)
        let page = MainPropertiesPage(parameter: parameter)
        window.contentViewController = page
        window.setContentSize(NSSize(width: 800, height: 500))

        // Opens at the pointer, kept inside the work area of the display under it, as upstream does.
        let pointer = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?.visibleFrame {
            let frame = window.frame
            window.setFrameOrigin(NSPoint(x: max(area.minX, min(area.maxX - frame.width, pointer.x)),
                                          y: max(area.minY, min(area.maxY - frame.height, pointer.y - frame.height))))
        }

        windows.insert(window)
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        page.tryNavigateToPage(defaultPage)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        (window.contentViewController as? MainPropertiesPage)?.dispose()
        windows.remove(window)
    }

    private static func subtitle(_ item: Any) -> String {
        switch item {
        case let drive as DriveItem: drive.text
        case let items as [ListedItem]: "SelectedItems".getLocalizedFormatResource(items.count)
        case let item as ListedItem: item.name ?? ""
        default: ""
        }
    }
}
