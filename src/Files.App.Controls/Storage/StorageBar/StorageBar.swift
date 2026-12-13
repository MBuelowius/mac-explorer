// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: WinUI RangeBase and its template islands -> an accessible AppKit control drawn in points.
public final class StorageBar: NSControl {
    public enum BarShapes { case square, soft, round }

    public var minimum = 0.0 { didSet { updateValue() } }
    public var maximum = 100.0 { didSet { updateValue() } }
    public var value = 0.0 { didSet { updateValue() } }
    public var percentCaution = 75.1 { didSet { needsDisplay = true } }
    public var percentCritical = 89.9 { didSet { needsDisplay = true } }
    public var valueBarHeight: CGFloat = 6 { didSet { updateHeight() } }
    public var trackBarHeight: CGFloat = 2 { didSet { updateHeight() } }
    public var barShape: BarShapes = .round { didSet { needsDisplay = true } }
    public var separatesValueAndTrack = true { didSet { needsDisplay = true } }
    public var percent: Double { Self.percentage(value, minimum: minimum, maximum: maximum) }
    public override var isEnabled: Bool { didSet { needsDisplay = true } }

    public init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        updateValue()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var intrinsicContentSize: NSSize {
        .init(width: NSView.noIntrinsicMetric, height: max(valueBarHeight, trackBarHeight))
    }

    public override func draw(_ dirtyRect: NSRect) {
        let usedWidth = bounds.width * percent / 100
        let trackColor = Self.trackColor(in: effectiveAppearance, enabled: isEnabled)
        let valueColor = Self.valueColor(in: effectiveAppearance, percent: percent, caution: percentCaution,
                                         critical: percentCritical, enabled: isEnabled)
        if separatesValueAndTrack, percent > 0, percent < 100 {
            let fade = min(1, percent / 2, (100 - percent) / 2)
            let gap = max(valueBarHeight, trackBarHeight) * fade
            let valueEnd = min(usedWidth, max(0, bounds.width - gap))
            drawSegment(x: bounds.minX, width: valueEnd, height: valueBarHeight * min(1, percent / 2), color: valueColor)
            drawSegment(x: bounds.minX + valueEnd + gap, width: bounds.width - valueEnd - gap,
                        height: trackBarHeight * min(1, (100 - percent) / 2), color: trackColor)
        } else {
            if percent < 100 { drawSegment(x: bounds.minX, width: bounds.width, height: trackBarHeight, color: trackColor) }
            drawSegment(x: bounds.minX, width: usedWidth, height: valueBarHeight, color: valueColor)
        }
    }

    private func drawSegment(x: CGFloat, width: CGFloat, height: CGFloat, color: NSColor) {
        guard width > 0, height > 0 else { return }
        let rect = NSRect(x: x, y: bounds.midY - height / 2, width: width, height: height)
        let radius: CGFloat = switch barShape {
        case .square: 0
        case .soft: min(width, height) / 4
        case .round: min(width, height) / 2
        }
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private func updateValue() {
        let fraction = percent / 100
        setAccessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
        needsDisplay = true
    }

    private func updateHeight() {
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    static func percentage(_ value: Double, minimum: Double, maximum: Double) -> Double {
        let fraction = (value - minimum) / (maximum - minimum)
        guard maximum > minimum, fraction.isFinite else { return 0 }
        return max(0, min(100, fraction * 100))
    }

    static func valueColor(in appearance: NSAppearance, percent: Double, caution: Double, critical: Double,
                           enabled: Bool) -> NSColor {
        guard enabled else { return .disabledControlTextColor }
        if percent >= critical { return appearance.filesColor(0xFFC42B1C, 0xFFFF99A4, contrast: .systemRed) }
        if percent >= caution { return appearance.filesColor(0xFF9D5D00, 0xFFFCE100, contrast: .systemOrange) }
        return .controlAccentColor
    }

    static func trackColor(in appearance: NSAppearance, enabled: Bool) -> NSColor {
        guard enabled else { return .disabledControlTextColor }
        return appearance.filesColor(0x65000000, 0x8BFFFFFF, contrast: .labelColor)
    }
}
