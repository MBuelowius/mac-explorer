// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: WinUI pointer capture and SelectionRectangle -> AppKit event tracking and a noninteractive overlay.
@MainActor
final class RectangleSelection: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        bounds.fill()
        NSColor.controlAccentColor.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }

    static func track(
        from event: NSEvent, in view: NSView, selectedPaths: Set<String>,
        intersects: (NSRect) -> Set<String>, update: (Set<String>, Bool) -> Void
    ) {
        guard let window = view.window else { return }
        window.makeFirstResponder(view)
        let strategy: any ItemSelectionStrategy
        if event.modifierFlags.contains(.command) { strategy = InvertPreviousItemSelectionStrategy() }
        else if event.modifierFlags.contains(.shift) { strategy = ExtendPreviousItemSelectionStrategy() }
        else { strategy = IgnorePreviousItemSelectionStrategy() }
        let start = view.convert(event.locationInWindow, from: nil)
        let overlay = RectangleSelection()
        defer { overlay.removeFromSuperview() }
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    update(selectedPaths, overlay.superview != nil)
                    break
                }
                continue
            }
            _ = view.autoscroll(with: event)
            let current = view.convert(event.locationInWindow, from: nil)
            let rect = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                              width: abs(start.x - current.x), height: abs(start.y - current.y))
            if overlay.superview == nil, hypot(rect.width, rect.height) >= 4 { view.addSubview(overlay) }
            let dragging = overlay.superview != nil
            if !dragging, event.type == .leftMouseDragged { continue }
            let paths = dragging ? intersects(rect.insetBy(dx: -0.5, dy: -0.5)) : []
            overlay.frame = rect
            overlay.needsDisplay = true
            update(strategy.selection(previous: selectedPaths, intersecting: paths), dragging)
            if event.type == .leftMouseUp { break }
        }
    }
}
