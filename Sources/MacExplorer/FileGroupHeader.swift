import AppKit

@MainActor
final class FileGroupHeader: NSView {
    let label = NSTextField(labelWithString: "")
    let countLabel = NSTextField(labelWithString: "")
    let subtitleLabel = NSTextField(wrappingLabelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.textColor = .secondaryLabelColor
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byCharWrapping
        subtitleLabel.maximumNumberOfLines = 0
        subtitleLabel.cell!.truncatesLastVisibleLine = false
        subtitleLabel.isHidden = true
        addSubview(label)
        addSubview(countLabel)
        addSubview(subtitleLabel)
    }

    func configure(title: String, count: Int, subtitle: String? = nil) {
        label.stringValue = title
        countLabel.stringValue = "\(count) \(count == 1 ? "item" : "items")"
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle == nil
        label.usesSingleLineMode = subtitle == nil
        label.cell!.wraps = subtitle != nil
        label.maximumNumberOfLines = subtitle == nil ? 1 : 0
        label.lineBreakMode = subtitle == nil ? .byTruncatingTail : .byCharWrapping
        label.cell!.truncatesLastVisibleLine = false
        setAccessibilityLabel(([title] + (subtitle.map { [$0] } ?? []) + [countLabel.stringValue]).joined(separator: ", "))
        toolTip = accessibilityLabel()
        needsLayout = true
    }

    func requiredHeight(forWidth width: CGFloat) -> CGFloat {
        textFrames(forWidth: width).height
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        let frames = textFrames(forWidth: bounds.width)
        label.frame = frames.title
        countLabel.frame = frames.count
        subtitleLabel.frame = frames.subtitle
    }

    // Collection sizing and rendering must use the same cell wrapping and font metrics.
    private func textFrames(forWidth width: CGFloat) -> (title: NSRect, count: NSRect, subtitle: NSRect, height: CGFloat) {
        let available = max(1, width - 32)
        let countSize = countLabel.cell!.cellSize
        let countWidth = min(available, ceil(countSize.width))
        let titleWidth = max(1, available - countWidth - 12)
        let titleSize = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: titleWidth, height: .greatestFiniteMagnitude))
        let rowHeight = max(ceil(titleSize.height), ceil(countSize.height))
        let rowY = subtitleLabel.isHidden ? (bounds.height - rowHeight) / 2 : 6
        let title = NSRect(x: 16, y: rowY + (rowHeight - ceil(titleSize.height)) / 2,
                           width: titleWidth, height: ceil(titleSize.height))
        let count = NSRect(x: width - 16 - countWidth, y: rowY + (rowHeight - ceil(countSize.height)) / 2,
                           width: countWidth, height: ceil(countSize.height))
        guard !subtitleLabel.isHidden else { return (title, count, .zero, 32) }
        let subtitleSize = subtitleLabel.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: available, height: .greatestFiniteMagnitude))
        let subtitle = NSRect(x: 16, y: rowY + rowHeight + 2, width: available, height: ceil(subtitleSize.height))
        return (title, count, subtitle, max(48, subtitle.maxY + 6))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
