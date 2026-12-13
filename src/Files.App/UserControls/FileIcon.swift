// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class FileIcon: NSImageView {
    private var task: Task<Void, Never>?

    isolated deinit { task?.cancel() }

    func update(_ item: ListedItem, size: CGFloat, model: ShellViewModel) {
        task?.cancel()
        imageScaling = .scaleProportionallyUpOrDown
        alphaValue = item.opacity
        image = model.icon(for: item)
        guard item.needsDelayedThumbnailLoad else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        task = Task { [weak self, weak model] in
            guard let thumbnail = await model?.thumbnail(for: item, size: size, scale: scale),
                  !Task.isCancelled else { return }
            self?.image = thumbnail
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
