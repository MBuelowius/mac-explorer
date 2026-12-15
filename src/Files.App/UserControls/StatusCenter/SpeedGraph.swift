// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: the Composition shape visual and its animated clip and line -> a view that redraws its path on each point.
// The background, fill and stroke keep upstream's accent alphas; the vertical fill gradient becomes a flat fill.
final class SpeedGraph: NSView {
    // x is the operation's progress in percent, y its speed.
    var points: [CGPoint] = [] {
        didSet {
            if points.count < oldValue.count { highestValue = 0 }
            needsDisplay = true
        }
    }

    private var highestValue = 0.0

    override var isFlipped: Bool { true }

    private func yValue(_ y: Double) -> Double {
        bounds.height - (highestValue == 0 ? 0 : y / highestValue) * (bounds.height - 48) - 4
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let rounded = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
        rounded.addClip()
        accent.withAlphaComponent(0x0F / 255).setFill()
        bounds.fill()

        guard let last = points.last else { return }
        highestValue = max(highestValue, points.map(\.y).max() ?? 0)
        let width = bounds.width
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: bounds.height))
        for point in points { path.line(to: NSPoint(x: width * point.x / 100, y: yValue(point.y))) }
        // A little extra so steep lines don't get cut off.
        path.line(to: NSPoint(x: width * last.x / 100 + 2, y: yValue(last.y)))
        path.line(to: NSPoint(x: width * last.x / 100 + 2, y: bounds.height))
        path.close()
        accent.withAlphaComponent((isDark ? 0x7F : 0x55) / 255).setFill()
        path.fill()
        accent.setStroke()
        path.lineWidth = 1
        path.stroke()

        accent.setFill()
        NSRect(x: 0, y: yValue(last.y), width: width, height: 1.5).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
