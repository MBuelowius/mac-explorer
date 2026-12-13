// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: WinUI RangeBase and RingShape -> an accessible AppKit control using clockwise AppKit paths.
public final class StorageRing: NSControl {
    public var minimum = 0.0 { didSet { updateValue() } }
    public var maximum = 100.0 { didSet { updateValue() } }
    public var value = 25.0 { didSet { updateValue() } }
    public var percentCaution = 75.01 { didSet { needsDisplay = true } }
    public var percentCritical = 90.01 { didSet { needsDisplay = true } }
    public var minAngle = 0.0 { didSet { needsDisplay = true } }
    public var maxAngle = 360.0 { didSet { needsDisplay = true } }
    public var startAngle = 0.0 { didSet { needsDisplay = true } }
    public var valueRingThickness: CGFloat = 3 { didSet { needsDisplay = true } }
    public var trackRingThickness: CGFloat = 1.5 { didSet { needsDisplay = true } }
    public var percent: Double { StorageBar.percentage(value, minimum: minimum, maximum: maximum) }
    public override var isEnabled: Bool { didSet { needsDisplay = true } }

    public init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        updateValue()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var intrinsicContentSize: NSSize { .init(width: 16, height: 16) }

    public override func draw(_ dirtyRect: NSRect) {
        let span = min(360, maxAngle - minAngle)
        let side = min(bounds.width, bounds.height)
        let valueThickness = max(0, min(side / 5, valueRingThickness))
        let trackThickness = max(0, min(side / 5, trackRingThickness))
        let thickness = max(valueThickness, trackThickness)
        let radius = (side - thickness) / 2
        guard span > 0, span.isFinite, startAngle.isFinite, radius > 0 else { return }

        let start = 90 - minAngle - startAngle
        let end = start - span
        let split = start - span * percent / 100
        let gap = min((start - split) / 2, (split - end) / 2, thickness * 0.75 / radius * 180 / .pi)
        let track = StorageBar.trackColor(in: effectiveAppearance, enabled: isEnabled)
        let fill = StorageBar.valueColor(in: effectiveAppearance, percent: percent, caution: percentCaution,
                                        critical: percentCritical, enabled: isEnabled)
        let fullRingGap = span == 360 ? gap : 0
        arc(from: split - gap / 2, to: end + fullRingGap / 2, radius: radius, thickness: trackThickness, color: track)
        arc(from: start - fullRingGap / 2, to: split + gap / 2, radius: radius, thickness: valueThickness, color: fill)
    }

    private func arc(from start: CGFloat, to end: CGFloat, radius: CGFloat, thickness: CGFloat, color: NSColor) {
        guard start > end, thickness > 0 else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let path = NSBezierPath()
        if start - end >= 360 {
            path.appendOval(in: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        } else {
            path.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        }
        path.lineWidth = thickness
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func updateValue() {
        let fraction = percent / 100
        setAccessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
        needsDisplay = true
    }
}
