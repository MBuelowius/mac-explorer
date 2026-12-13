// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

import AppKit

public final class BladeItem: NSView {
    // macOS: WinUI GridSplitter manipulation -> an AppKit resize cursor over a straight divider.
    private final class Divider: NSView {
        weak var blade: BladeItem?
        private var start: (x: CGFloat, width: CGFloat)?

        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.separatorColor.setFill()
            NSRect(x: bounds.midX, y: 0, width: 1, height: bounds.height).fill()
        }

        override func mouseDown(with event: NSEvent) {
            guard let blade else { return }
            if event.clickCount == 2 { blade.fitWidth(); return }
            start = (event.locationInWindow.x, blade.width.constant)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            blade?.width.constant = max(150, start.width + event.locationInWindow.x - start.x)
        }

        override func mouseUp(with event: NSEvent) { start = nil }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    }

    private lazy var width = widthAnchor.constraint(equalToConstant: 200)
    public var preferredWidth: (() -> CGFloat)?

    public init(content: NSView) {
        super.init(frame: .zero)
        let divider = Divider()
        divider.blade = self
        addSubview(content)
        addSubview(divider)
        content.translatesAutoresizingMaskIntoConstraints = false
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            width,
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: divider.leadingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 5)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public func fitWidth() {
        width.constant = max(150, preferredWidth?() ?? 200)
    }
}
