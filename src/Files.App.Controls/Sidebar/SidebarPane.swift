// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class SidebarPane: NSView {
    let scrollViewer = NSScrollView()
    private let overlaySurface = NSGlassEffectView()
    private let sidebarSurface = NSVisualEffectView()
    private let paneContent = NSView()
    private let contentStack = NSStackView()
    private var top: NSLayoutConstraint!
    private var horizontal: [NSLayoutConstraint] = []
    private var sidebarContent: NSView?
    private var showsBorder = false
    private var brush: NSColor = .clear
    private var isOverlay = false

    init(outline: NSOutlineView) {
        super.init(frame: .zero)
        // macOS: upstream's floating pane is a flat card (CardBackgroundFillColorSecondary, CardStroke, radius 8), so it
        // stays a flat layer; the docked pane takes the AppKit sidebar material, and the minimal-mode overlay,
        // Acrylic upstream, Liquid Glass.
        sidebarSurface.material = .sidebar
        sidebarSurface.blendingMode = .behindWindow
        sidebarSurface.state = .followsWindowActiveState
        overlaySurface.cornerRadius = 8
        overlaySurface.isHidden = true
        for view in [sidebarSurface, overlaySurface, paneContent] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        // macOS: ScrollViewer scroll dynamics -> native NSScrollView elasticity and scrollers.
        scrollViewer.drawsBackground = false
        scrollViewer.hasVerticalScroller = true
        scrollViewer.autohidesScrollers = true
        scrollViewer.documentView = outline

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 0
        contentStack.addArrangedSubview(scrollViewer)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        paneContent.addSubview(contentStack)
        top = contentStack.topAnchor.constraint(equalTo: paneContent.topAnchor, constant: 2)
        horizontal = [
            contentStack.leadingAnchor.constraint(equalTo: paneContent.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: paneContent.trailingAnchor)
        ]
        NSLayoutConstraint.activate(horizontal + [
            top, contentStack.bottomAnchor.constraint(equalTo: paneContent.bottomAnchor),
            scrollViewer.widthAnchor.constraint(equalTo: contentStack.widthAnchor)
        ])
        paneContent.wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func applyChrome(floating: Bool, overlay: Bool, brush: NSColor) {
        overlaySurface.isHidden = !overlay
        sidebarSurface.isHidden = overlay || floating
        isOverlay = overlay
        self.brush = brush
        top.constant = floating ? 2 : 8
        horizontal[0].constant = floating ? 0 : 4
        horizontal[1].constant = floating ? 0 : -4
        scrollViewer.contentInsets.bottom = floating ? 0 : 16
        showsBorder = floating || overlay
        updateBorder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        let appearance = effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            paneContent.layer?.cornerRadius = showsBorder ? 8 : 0
            paneContent.layer?.backgroundColor = isOverlay ? nil : brush.cgColor
            paneContent.layer?.borderWidth = showsBorder ? 1 : 0
            // macOS: CardStrokeColorDefault -> the separator colour, which stays visible in dark mode.
            paneContent.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    func setSidebarContent(_ view: NSView?) {
        sidebarContent?.removeFromSuperview()
        sidebarContent = view
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        paneContent.addSubview(view, positioned: .below, relativeTo: contentStack)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: paneContent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: paneContent.trailingAnchor),
            view.topAnchor.constraint(equalTo: paneContent.topAnchor),
            view.bottomAnchor.constraint(equalTo: paneContent.bottomAnchor)
        ])
    }

    func setHeader(_ header: NSView?, replacing old: NSView?) {
        old?.removeFromSuperview()
        if let header {
            contentStack.insertArrangedSubview(header, at: 0)
            header.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        }
    }

    func setFooter(_ footer: NSView?, replacing old: NSView?) {
        old?.removeFromSuperview()
        if let footer {
            contentStack.addArrangedSubview(footer)
            footer.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        }
    }
}

final class SidebarResizer: NSView {
    weak var sidebar: SidebarView?
    private var start: (x: CGFloat, width: CGFloat)?
    private var tracking: NSTrackingArea?
    private var pointerOver = false { didSet { needsDisplay = true } }

    init(label: String) {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel(label)
        // macOS: WinUI system focus visuals -> the AppKit keyboard focus ring.
        focusRingType = .default
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // macOS: a click or drag leaves the resizer unfocused, as AppKit buttons do; it takes focus only with Full Keyboard Access.
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(rect: bounds).fill() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    // macOS: WinUI's GridSplitter size cursor -> the native AppKit resize cursor.
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseEntered(with event: NSEvent) { pointerOver = true }
    override func mouseExited(with event: NSEvent) { pointerOver = false }

    override func draw(_ dirtyRect: NSRect) {
        if start != nil || pointerOver {
            (start != nil ? NSColor.secondaryLabelColor : .separatorColor).setFill()
            NSBezierPath(rect: bounds).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            sidebar?.toggleCompact()
        } else if let sidebar {
            start = (event.locationInWindow.x, sidebar.visiblePaneWidth)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let start { sidebar?.resizePane(to: start.width + event.locationInWindow.x - start.x) }
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard let sidebar else { return }
        switch event.keyCode {
        case 36, 49: sidebar.toggleCompact()
        case 123, 124:
            let increment: CGFloat = event.modifierFlags.contains(.control) ? 5 : 1
            if sidebar.displayMode == .compact {
                if event.keyCode == 124 { sidebar.toggleCompact() }
            } else {
                sidebar.resizePane(to: sidebar.openPaneLength + (event.keyCode == 124 ? increment : -increment))
            }
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        sidebar?.toggleCompact()
        return sidebar != nil
    }

    override func accessibilityValue() -> Any? { sidebar?.visiblePaneWidth }
    override func accessibilityPerformIncrement() -> Bool {
        guard let sidebar else { return false }
        if sidebar.displayMode == .compact { sidebar.toggleCompact() } else {
            sidebar.resizePane(to: sidebar.openPaneLength + 5)
        }
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard let sidebar else { return false }
        if sidebar.displayMode == .expanded { sidebar.resizePane(to: sidebar.openPaneLength - 5) }
        return true
    }
}
