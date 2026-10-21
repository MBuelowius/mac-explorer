import AppKit

@MainActor
final class ChromeGlassBackdrop: NSView {
    private let glass = NSGlassEffectView()
    private let solid = NSBox()
    let contentView = NSView()

    init(frame: NSRect = .zero, cornerRadius: CGFloat = 12) {
        super.init(frame: frame)
        glass.style = .regular
        glass.cornerRadius = cornerRadius
        contentView.frame = bounds
        contentView.autoresizingMask = [.width, .height]
        glass.contentView = contentView
        solid.boxType = .custom
        solid.contentViewMargins = .zero
        solid.cornerRadius = cornerRadius
        solid.fillColor = .windowBackgroundColor
        for background in [glass, solid] {
            background.frame = bounds
            background.autoresizingMask = [.width, .height]
            addSubview(background)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,
            selector: #selector(refreshAccessibility),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refreshAccessibility()
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic glass backdrop") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        contentView.subviews.isEmpty ? nil : super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAccessibility()
    }

    @objc private func refreshAccessibility() {
        applyAccessibility(reducedTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                           increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }

    func applyAccessibility(reducedTransparency: Bool, increasedContrast: Bool) {
        let useSolid = reducedTransparency || increasedContrast
        let hostChanges = useSolid ? solid.contentView !== contentView : glass.contentView !== contentView
        let focused = window?.firstResponder as? NSView
        let restoreFocus = hostChanges && focused?.isDescendant(of: contentView) == true
        if hostChanges {
            if useSolid {
                glass.contentView = nil
                solid.contentView = contentView
            } else {
                solid.contentView = nil
                glass.contentView = contentView
            }
        }
        glass.isHidden = useSolid
        solid.isHidden = !glass.isHidden
        solid.borderColor = increasedContrast ? .labelColor : .separatorColor
        solid.borderWidth = increasedContrast ? 1 : 0.5
        if #available(macOS 27, *) {
            glass.effectIsInteractive = !useSolid && !contentView.subviews.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        if restoreFocus { window?.makeFirstResponder(focused) }
    }
}
