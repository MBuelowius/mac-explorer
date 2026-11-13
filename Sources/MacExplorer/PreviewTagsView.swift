import AppKit
import ExplorerCore

// Files' MIT Info Pane tag actions are adapted to the native indexed folder route;
// cached Finder colors replace database colors without a global search or tag mutation.
@MainActor
private final class PreviewTagButton: NSButton {
    var activate: (() -> Void)?

    init(tag: FileTag) {
        super.init(frame: .zero)
        title = tag.name
        attributedTitle = NSAttributedString(string: tag.name, attributes: [.foregroundColor: NSColor.labelColor])
        image = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [DetailsTagLayout.color(tag.color)]))
        imagePosition = .imageLeading
        imageScaling = .scaleProportionallyDown
        bezelStyle = .inline
        setButtonType(.momentaryPushIn)
        cell?.lineBreakMode = .byTruncatingTail
        focusRingType = .exterior
        toolTip = "Find tag “\(tag.name)” in the indexed folder/subfolders"
        setAccessibilityRole(.button)
        setAccessibilityLabel("Find tag “\(tag.name)” in this indexed folder and subfolders")
        setAccessibilityHelp(toolTip)
        target = self
        action = #selector(findTag(_:))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var canActivate: Bool {
        isEnabled && !isHiddenOrHasHiddenAncestor && window != nil && activate != nil
    }

    override var acceptsFirstResponder: Bool { canActivate }
    override func accessibilityPerformPress() -> Bool {
        guard canActivate else { return false }
        return sendAction(action, to: target)
    }
    @objc private func findTag(_ sender: Any?) {
        guard canActivate else { return }
        activate?()
    }
}

@MainActor
final class PreviewTagsView: NSView {
    private var binding = UUID()
    private var buttons: [NSButton] = []
    private let none = NSTextField(labelWithString: "None")
    private var measuredHeight: CGFloat = 0

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: measuredHeight) }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = frame.width != newSize.width
        super.setFrameSize(newSize)
        if widthChanged { needsLayout = true }
    }

    func configure(tags: [FileTag], activate: ((FileTag) -> Void)?) {
        binding = UUID()
        for button in buttons { button.removeFromSuperview() }
        buttons = []
        none.removeFromSuperview()
        let current = binding
        for tag in tags {
            let button = PreviewTagButton(tag: tag)
            button.isEnabled = activate != nil && !tag.name.isEmpty
            button.activate = { [weak self, weak button] in
                guard let self, let button, self.binding == current,
                      button.superview === self, !self.isHiddenOrHasHiddenAncestor else { return }
                activate?(tag)
            }
            buttons.append(button)
            addSubview(button)
        }
        if tags.isEmpty {
            none.textColor = .secondaryLabelColor
            addSubview(none)
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        let width = max(0, bounds.width)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for button in buttons {
            let size = button.intrinsicContentSize
            let fittedWidth = min(width, max(0, size.width))
            let height = max(24, size.height)
            if x > 0, x + fittedWidth > width {
                x = 0
                y += rowHeight + 4
                rowHeight = 0
            }
            button.frame = NSRect(x: x, y: y, width: fittedWidth, height: height)
            x += fittedWidth + 6
            rowHeight = max(rowHeight, height)
        }
        if buttons.isEmpty {
            none.frame = NSRect(x: 0, y: 0, width: width, height: 20)
            rowHeight = 20
        }
        let height = y + rowHeight
        if measuredHeight != height {
            measuredHeight = height
            invalidateIntrinsicContentSize()
        }
    }
}
