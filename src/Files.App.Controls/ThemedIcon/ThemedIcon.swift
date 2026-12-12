// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import QuartzCore

public final class ThemedIcon: NSView {
    public var style: String? { didSet { applyStyle() } }
    public var iconType: ThemedIconTypes = .layered { didSet { rebuild() } }
    public var iconColorType: ThemedIconColorType = .none { didSet { rebuild() } }
    public var toggleBehavior: ToggleBehaviors = .auto { didSet { rebuild() } }
    public var isFilled = false { didSet { rebuild() } }
    public var isToggled = false { didSet { rebuild() } }
    public var isHighContrast: Bool {
        get { highContrastOverride ?? effectiveAppearance.filesHighContrast }
        set { highContrastOverride = newValue; rebuild() }
    }
    public var isEnabled = true { didSet { rebuild() } }
    public var color: NSColor? { didSet { rebuild() } }
    public var foreground: NSColor? { didSet { rebuild() } }
    public var iconSize: CGFloat? {
        didSet {
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }
    public var outlineIconData = "" { didSet { if !applyingStyle { rebuild() } } }
    public var filledIconData = "" { didSet { if !applyingStyle { rebuild() } } }
    public var layers: [ThemedIconLayer] = [] { didSet { if !applyingStyle { rebuild() } } }

    private var highContrastOverride: Bool?
    private var parsedPaths: [String: XAMLPathGeometry] = [:]
    private var definition: ThemedIconStyle?
    private var applyingStyle = false
    private var shapes: [(CAShapeLayer, CGPath)] = []

    public init(style: String? = nil) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
        applyStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var intrinsicContentSize: NSSize {
        .init(width: iconSize ?? definition?.width ?? 16, height: iconSize ?? definition?.height ?? 16)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        rebuild()
    }

    public override func layout() {
        super.layout()
        let designSize = self.designSize
        let size = intrinsicContentSize
        let side = min(bounds.width, bounds.height, size.width, size.height)
        let scale = side / designSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (shape, path) in shapes {
            shape.frame = bounds
            var transform = CGAffineTransform(
                a: scale, b: 0, c: 0, d: -scale,
                tx: (bounds.width - side) / 2, ty: (bounds.height + side) / 2
            )
            shape.path = path.copy(using: &transform)
        }
        CATransaction.commit()
    }

    private func applyStyle() {
        definition = style.flatMap(ThemedIconStyle.named)
        parsedPaths.removeAll(keepingCapacity: true)
        applyingStyle = true
        outlineIconData = definition?.outlineIconData ?? ""
        filledIconData = definition?.filledIconData ?? ""
        layers = definition?.layers ?? []
        applyingStyle = false
        invalidateIntrinsicContentSize()
        rebuild()
    }

    private func rebuild() {
        guard let layer else { return }
        shapes.forEach { $0.0.removeFromSuperlayer() }
        shapes.removeAll(keepingCapacity: true)
        for entry in drawingLayers() {
            let shape = CAShapeLayer()
            shape.fillRule = entry.rule
            shape.fillColor = entry.color
            shape.opacity = entry.opacity
            layer.addSublayer(shape)
            shapes.append((shape, entry.path))
        }
        needsLayout = true
    }

    private var designSize: CGFloat { definition?.iconSize ?? iconSize ?? 16 }

    func makeImage() -> NSImage? {
        let entries = drawingLayers()
        guard !entries.isEmpty else { return nil }
        let size = intrinsicContentSize
        let scale = min(size.width, size.height) / designSize
        return NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            context.scaleBy(x: scale, y: scale)
            for entry in entries {
                context.addPath(entry.path)
                context.setFillColor(entry.color)
                context.setAlpha(CGFloat(entry.opacity))
                context.fillPath(using: entry.rule == .evenOdd ? .evenOdd : .winding)
            }
            context.restoreGState()
            return true
        }
    }

    private func drawingLayers() -> [(path: CGPath, rule: CAShapeLayerFillRule, color: CGColor, opacity: Float)] {
        let toggled = toggleBehavior == .on || (toggleBehavior == .auto && isToggled)
        let filled = toggled || isFilled
        let layered = !filled && isEnabled && !isHighContrast && iconType == .layered
        let pathData = filled && !filledIconData.isEmpty ? filledIconData : outlineIconData
        let visibleLayers = layered && !layers.isEmpty ? layers : [
            .init(pathData: pathData, layerType: filled ? .accent : .base,
                  layerSize: designSize, opacity: 1)
        ]
        var result: [(CGPath, CAShapeLayerFillRule, CGColor, Float)] = []
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for entry in visibleLayers {
                guard let geometry = parsedPaths[entry.pathData] ?? XAMLPathGeometry(entry.pathData) else { continue }
                parsedPaths[entry.pathData] = geometry
                let offset = (designSize - entry.layerSize) / 2
                var transform = CGAffineTransform(translationX: offset, y: offset)
                result.append((
                    geometry.path.copy(using: &transform) ?? geometry.path, geometry.fillRule,
                    fill(entry.layerType, layered: layered, toggled: toggled).cgColor, entry.opacity
                ))
            }
        }
        return result
    }

    private func fill(_ role: ThemedIconLayerType, layered: Bool, toggled: Bool) -> NSColor {
        let appearance = effectiveAppearance
        // macOS: WinUI accent and text-on-accent brushes -> AppKit's accent and selected-content colors.
        let accent = NSColor.controlAccentColor
        let accentContrast = NSColor.alternateSelectedControlTextColor
        let disabled = appearance.filesColor(0x5C000000, 0x5DFFFFFF, contrast: .disabledControlTextColor)
        if !isEnabled { return toggled ? accentContrast.withAlphaComponent(0.55) : disabled }
        if toggled { return accentContrast }

        let base = appearance.filesColor(0xDB161616, 0xDBF0F0F0, contrast: .labelColor)
        let alt = appearance.filesColor(0x66F0F0F0, 0x66161616, contrast: .windowBackgroundColor)
        if layered && role == .base { return base }
        if layered && role == .alt { return alt }

        switch (iconColorType, layered && role == .accentContrast) {
        case (.critical, false): return appearance.filesColor(0xFFC42B1C, 0xFFFF99A4, contrast: accent)
        case (.critical, true): return appearance.filesColor(0xFFFDE7E9, 0xFF442726, contrast: .windowBackgroundColor)
        case (.caution, false): return appearance.filesColor(0xFF9D5D00, 0xFFFCE100, contrast: accent)
        case (.caution, true): return appearance.filesColor(0xFFFFF4CE, 0xFF433519, contrast: .windowBackgroundColor)
        case (.success, false): return appearance.filesColor(0xFF0F7B0F, 0xFF6CCB5F, contrast: accent)
        case (.success, true): return appearance.filesColor(0xFFDFF6DD, 0xFF393D1B, contrast: .windowBackgroundColor)
        case (.neutral, false): return appearance.filesColor(0xFF8A8A8A, 0xFF9D9D9D, contrast: accent)
        case (.neutral, true): return appearance.filesColor(0x06000000, 0x08FFFFFF, contrast: .windowBackgroundColor)
        case (.custom, true): return foreground ?? accentContrast
        case (.custom, false): return color ?? base
        case (_, true): return accentContrast
        case (.accent, false): return accent
        default: return role == .accent ? accent : base
        }
    }
}
