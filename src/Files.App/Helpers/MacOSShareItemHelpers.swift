// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

// macOS: the Windows share sheet (DataTransferManager) -> NSSharingServicePicker anchored to what invoked it.
@MainActor
final class MacOSShareItemHelpers: ShareItemHelpers {
    private var picker: NSSharingServicePicker?

    // macOS: upstream's web-link shortcuts do not exist here (IShortcutItem.isUrl is always false), so a shortcut never shares.
    static func isItemShareable(_ item: ListedItem) -> Bool {
        !item.isHiddenItem && (!item.isShortcut || item.isLinkItem) && (!item.isFolder || item.isArchive)
    }

    func shareItemsAsync(_ items: [ListedItem], in page: any IShellPage) async throws {
        let urls = items.compactMap(\.itemPath).map(URL.init(fileURLWithPath:))
        guard !urls.isEmpty, let window = (page as? NSView)?.window, let content = window.contentView else { return }
        let picker = NSSharingServicePicker(items: urls)
        self.picker = picker
        let (view, rect) = toolbarButton(in: window) ?? selectedItem(in: window) ?? (content, content.bounds)
        picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    // ponytail: the toolbar drops its sender before the command runs, so the click that is still the current event
    // locates the button; thread the sender through ToolbarItem.commandParameter if this ever misfires.
    private func toolbarButton(in window: NSWindow) -> (NSView, NSRect)? {
        guard let event = NSApp.currentEvent, event.window === window,
              [.leftMouseUp, .leftMouseDown].contains(event.type),
              let frame = window.contentView?.superview,
              let hit = frame.hitTest(frame.convert(event.locationInWindow, from: nil)),
              let button = sequence(first: hit, next: \.superview).first(where: { $0 is ToolbarButton })
        else { return nil }
        return (button, button.bounds)
    }

    private func selectedItem(in window: NSWindow) -> (NSView, NSRect)? {
        switch window.firstResponder {
        case let table as NSTableView where table.selectedRow >= 0:
            (table, table.rect(ofRow: table.selectedRow))
        case let collection as NSCollectionView:
            collection.selectionIndexPaths.first.flatMap { collection.layoutAttributesForItem(at: $0)?.frame }.map { (collection, $0) }
        default:
            nil
        }
    }
}
