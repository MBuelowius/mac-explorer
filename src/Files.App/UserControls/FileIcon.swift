// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class FileIcon: NSImageView {
    private var task: Task<Void, Never>?
    private var syncBadge: NSImageView?

    isolated deinit { task?.cancel() }

    func update(_ item: ListedItem, size: CGFloat, model: ShellViewModel, showsSyncStatus: Bool = true) {
        task?.cancel()
        imageScaling = .scaleProportionallyUpOrDown
        alphaValue = item.opacity
        image = model.icon(for: item)
        updateSyncBadge(showsSyncStatus ? item.syncStatusUI : nil, size: size)
        guard item.needsDelayedThumbnailLoad, Self.loadsThumbnail(size: size) else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        task = Task { [weak self, weak model] in
            guard let thumbnail = await model?.thumbnail(for: item, size: size, scale: scale),
                  !Task.isCancelled else { return }
            self?.image = thumbnail
        }
    }

    // Upstream ShellViewModel asks for the icon only below 48 px: a 16 pt page preview is a blank white square.
    nonisolated static func loadsThumbnail(size: CGFloat) -> Bool { size >= 48 }

    // macOS: WinUI status glyph overlay -> an SF Symbol in the icon's bottom corner.
    private func updateSyncBadge(_ status: CloudDriveSyncStatusUI?, size: CGFloat) {
        guard let glyph = status?.glyph else {
            syncBadge?.isHidden = true
            return
        }
        let badge = syncBadge ?? NSImageView()
        if syncBadge == nil {
            badge.translatesAutoresizingMaskIntoConstraints = false
            addSubview(badge)
            NSLayoutConstraint.activate([badge.trailingAnchor.constraint(equalTo: trailingAnchor), badge.bottomAnchor.constraint(equalTo: bottomAnchor)])
            syncBadge = badge
        }
        badge.isHidden = false
        badge.image = NSImage(systemSymbolName: glyph, accessibilityDescription: status?.syncStatusString)?
            .withSymbolConfiguration(.init(pointSize: min(16, max(9, size * 0.2)), weight: .semibold))
        badge.contentTintColor = .secondaryLabelColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
