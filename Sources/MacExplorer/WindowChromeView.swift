import AppKit

@MainActor
private final class OpaqueWindowBackground: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
class WindowMaterialView: NSVisualEffectView {
    private let opaqueBackground = OpaqueWindowBackground()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .underWindowBackground
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        opaqueBackground.frame = bounds
        opaqueBackground.autoresizingMask = [.width, .height]
        addSubview(opaqueBackground)
        NSWorkspace.shared.notificationCenter.addObserver(self,
            selector: #selector(refreshTransparency),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refreshTransparency()
    }

    required init?(coder: NSCoder) { fatalError("Programmatic window material") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshTransparency()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        opaqueBackground.needsDisplay = true
    }

    @objc private func refreshTransparency() {
        opaqueBackground.isHidden = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        opaqueBackground.needsDisplay = true
    }
}

@MainActor
final class WindowChromeView: WindowMaterialView {
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        Self.handleTitlebarClick(event, window: window)
    }

    static func handleTitlebarClick(_ event: NSEvent, window: NSWindow) {
        guard event.type == .leftMouseDown, !window.styleMask.contains(.fullScreen) else { return }
        if event.clickCount == 2 {
            // Read the system preference on each click so Settings changes apply immediately.
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")?.lowercased() ?? "maximize" {
            case "minimize":
                if window.styleMask.contains(.miniaturizable) { window.performMiniaturize(nil) }
            case "maximize", "zoom", "fill":
                if window.styleMask.contains(.resizable) { window.performZoom(nil) }
            default:
                break
            }
        } else if window.isMovable {
            window.performDrag(with: event)
        }
    }
}
