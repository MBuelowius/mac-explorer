// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine
import QuickLookUI

// macOS: Windows preview popup providers -> the system Quick Look panel, driven through its responder-chain controller.
@MainActor
final class PreviewPopupService: NSObject, IPreviewPopupService, @preconcurrency QLPreviewPanelDataSource,
    @preconcurrency QLPreviewPanelDelegate {
    struct Items {
        private(set) var urls: [URL] = []
        private(set) var index = 0

        // Keeps the previewed item when it is still selected, so a selection change does not jump the panel back.
        mutating func update(paths: [String], current: String?) {
            let current = current.map(URL.init(fileURLWithPath:)) ?? (urls.indices.contains(index) ? urls[index] : nil)
            urls = paths.map(URL.init(fileURLWithPath:))
            index = current.flatMap(urls.firstIndex(of:)) ?? 0
        }

        mutating func step(_ delta: Int) {
            guard !urls.isEmpty else { return }
            index = (index + delta + urls.count) % urls.count
        }

        // Left/up go back and right/down go forward, as in Finder's panel for a multiple selection.
        static func delta(forKeyCode keyCode: UInt16) -> Int? {
            switch keyCode {
            case 123, 126: -1
            case 124, 125: 1
            default: nil
            }
        }
    }

    private var items = Items()
    private var selectionChanges: AnyCancellable?
    private weak var controller: NSWindow?
    private var context: any IContentPageContext { Ioc.default.getRequiredService(IContentPageContext.self) }

    func togglePreviewPopupAsync(_ path: String) async throws {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return
        }
        guard let panel = QLPreviewPanel.shared() else { throw CocoaError(.featureUnsupported) }
        panel.makeKeyAndOrderFront(nil)
        if panel.dataSource === self { reload(panel, current: path) }
    }

    // macOS: upstream's LaunchPreviewPopupAction switches the preview on selection changes; the port's actions are
    // values without subscriptions, so the panel controller follows the selection itself.
    func beginControl(_ panel: QLPreviewPanel, from window: NSWindow) {
        controller = window
        panel.dataSource = self
        panel.delegate = self
        reload(panel, current: nil)
        selectionChanges = context.propertyChanged
            .filter { $0 == "selectedItems" || $0.isEmpty }
            .sink { [weak self, weak panel] _ in
                if let self, let panel { reload(panel, current: nil) }
            }
    }

    func endControl(_ panel: QLPreviewPanel) {
        selectionChanges = nil
        controller = nil
        panel.dataSource = nil
        panel.delegate = nil
    }

    private func reload(_ panel: QLPreviewPanel, current: String?) {
        let previous = items
        items.update(paths: context.selectedItems.compactMap(\.itemPath), current: current)
        if items.urls != previous.urls { panel.reloadData() }
        if panel.currentPreviewItemIndex != items.index { panel.currentPreviewItemIndex = items.index }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        items.urls[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if event.keyCode == 49 {
            panel.orderOut(nil)
            return true
        }
        guard let delta = Items.delta(forKeyCode: event.keyCode) else { return false }
        if items.urls.count > 1 {
            items.step(delta)
            panel.currentPreviewItemIndex = items.index
        } else {
            // A single previewed item moves the file list selection instead, and the panel follows it.
            controller?.firstResponder?.keyDown(with: event)
        }
        return true
    }
}
