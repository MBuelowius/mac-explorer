import AppKit

@MainActor
private final class WindowBackdropView: WindowMaterialView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class FilesWindow: NSWindow {
    private struct NormalPlacement {
        let frame: NSRect
        let minimum: NSSize
        let level: NSWindow.Level
        let collectionBehavior: NSWindow.CollectionBehavior
    }

    private var normalPlacement: NormalPlacement?
    private var backdrop: WindowBackdropView?
    private weak var buttonChrome: NSView?
    private var buttonRowHeight: CGFloat = 0
    private var transitioningFullScreen = false
    private var fullScreenRestorationFrame: NSRect?

    var isCompactOverlay: Bool { normalPlacement != nil }
    var restorationFrame: NSRect { normalPlacement?.frame ?? fullScreenRestorationFrame ?? frame }

    override var contentView: NSView? {
        didSet { installBackdrop() }
    }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect,
                   styleMask: style.union([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]),
                   backing: backingStoreType, defer: flag)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        installBackdrop()

        let center = NotificationCenter.default
        for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
            center.addObserver(self, selector: #selector(willChangeFullScreen(_:)), name: name, object: self)
        }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            center.addObserver(self, selector: #selector(didChangeFullScreen(_:)), name: name, object: self)
        }
        center.addObserver(self, selector: #selector(updateWindowButtonAlignment),
                           name: NSWindow.didResizeNotification, object: self)
    }

    convenience init(contentRect: NSRect) {
        self.init(contentRect: contentRect, styleMask: [], backing: .buffered, defer: false)
    }

    private func installBackdrop() {
        guard let contentView else { return }
        let view = backdrop ?? WindowBackdropView(frame: contentView.bounds)
        backdrop = view
        if view.superview !== contentView {
            view.removeFromSuperview()
            view.frame = contentView.bounds
            view.autoresizingMask = [.width, .height]
            contentView.addSubview(view, positioned: .below, relativeTo: nil)
        }
    }

    @discardableResult
    func setCompactOverlay(_ compact: Bool) -> Bool {
        if compact == isCompactOverlay { return true }
        guard !transitioningFullScreen, !styleMask.contains(.fullScreen) else { return false }

        if compact {
            normalPlacement = NormalPlacement(frame: frame, minimum: minSize, level: level,
                                              collectionBehavior: collectionBehavior)
            minSize = NSSize(width: 320, height: 240)
            level = .floating
            var behavior = collectionBehavior
            behavior.subtract([.fullScreenPrimary, .fullScreenAuxiliary, .fullScreenAllowsTiling])
            behavior.formUnion([.fullScreenNone, .fullScreenDisallowsTiling])
            collectionBehavior = behavior
            let compactFrame = NSRect(x: frame.maxX - 400, y: frame.maxY - 350, width: 400, height: 350)
            setFrame(Self.constrainToVisibleScreen(compactFrame, minimum: minSize), display: true)
        } else if let placement = normalPlacement {
            level = placement.level
            collectionBehavior = placement.collectionBehavior
            minSize = placement.minimum
            setFrame(Self.constrainToVisibleScreen(placement.frame, minimum: placement.minimum), display: true)
            normalPlacement = nil
        }
        updateWindowButtonAlignment()
        return true
    }

    static func constrainToVisibleScreen(_ rect: NSRect, minimum: NSSize) -> NSRect {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect }
        let candidate = rect.origin.x.isFinite && rect.origin.y.isFinite &&
            rect.width.isFinite && rect.height.isFinite ? rect : NSRect(origin: .zero, size: minimum)
        let overlapping = screens.max {
            let left = candidate.intersection($0.visibleFrame)
            let right = candidate.intersection($1.visibleFrame)
            return max(0, left.width) * max(0, left.height) < max(0, right.width) * max(0, right.height)
        }
        let screen: NSScreen?
        if let overlapping, candidate.intersects(overlapping.visibleFrame) {
            screen = overlapping
        } else {
            screen = screens.min {
                let left = $0.visibleFrame
                let right = $1.visibleFrame
                let leftX = max(left.minX - candidate.midX, 0, candidate.midX - left.maxX)
                let leftY = max(left.minY - candidate.midY, 0, candidate.midY - left.maxY)
                let rightX = max(right.minX - candidate.midX, 0, candidate.midX - right.maxX)
                let rightY = max(right.minY - candidate.midY, 0, candidate.midY - right.maxY)
                return hypot(leftX, leftY) < hypot(rightX, rightY)
            }
        }
        guard let visible = screen?.visibleFrame else { return candidate }
        let width = min(visible.width, max(1, minimum.width, candidate.width))
        let height = min(visible.height, max(1, minimum.height, candidate.height))
        return NSRect(x: min(max(candidate.minX, visible.minX), visible.maxX - width),
                      y: min(max(candidate.minY, visible.minY), visible.maxY - height),
                      width: width, height: height)
    }

    @discardableResult
    func alignWindowButtons(in chrome: NSView, rowHeight: CGFloat) -> CGFloat {
        guard chrome.window === self, rowHeight > 0 else { return 0 }
        buttonChrome = chrome
        buttonRowHeight = rowHeight
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { standardWindowButton($0) }
        if !transitioningFullScreen, !styleMask.contains(.fullScreen) {
            let height = min(rowHeight, chrome.bounds.height)
            let center = NSPoint(x: chrome.bounds.midX,
                                 y: chrome.isFlipped ? chrome.bounds.minY + height / 2 : chrome.bounds.maxY - height / 2)
            for button in buttons {
                guard let parent = button.superview else { continue }
                let target = parent.convert(center, from: chrome)
                button.setFrameOrigin(NSPoint(x: button.frame.minX, y: target.y - button.frame.height / 2))
            }
        }
        let frames = buttons.map { chrome.convert($0.bounds, from: $0) }
        if windowTitlebarLayoutDirection == .rightToLeft {
            return frames.map { chrome.bounds.maxX - $0.minX }.max() ?? 0
        }
        return frames.map { $0.maxX - chrome.bounds.minX }.max() ?? 0
    }

    @objc private func updateWindowButtonAlignment() {
        if let buttonChrome { alignWindowButtons(in: buttonChrome, rowHeight: buttonRowHeight) }
    }

    @objc private func willChangeFullScreen(_ notification: Notification) {
        if notification.name == NSWindow.willEnterFullScreenNotification {
            fullScreenRestorationFrame = restorationFrame
        }
        transitioningFullScreen = true
    }

    @objc private func didChangeFullScreen(_ notification: Notification) {
        transitioningFullScreen = false
        if notification.name == NSWindow.didExitFullScreenNotification {
            fullScreenRestorationFrame = nil
        }
        updateWindowButtonAlignment()
    }
}
