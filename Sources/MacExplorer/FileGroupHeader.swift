import AppKit

@MainActor
final class FileGroupHeader: NSView {
    let label = NSTextField(labelWithString: "")
    let countLabel = NSTextField(labelWithString: "")
    let subtitleLabel = NSTextField(labelWithString: "")
    private var singleLineConstraints: [NSLayoutConstraint] = []
    private var subtitleConstraints: [NSLayoutConstraint] = []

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
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        addSubview(countLabel)
        addSubview(subtitleLabel)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -12),
            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            countLabel.centerYAnchor.constraint(equalTo: label.centerYAnchor)
        ])
        singleLineConstraints = [label.centerYAnchor.constraint(equalTo: centerYAnchor)]
        subtitleConstraints = [
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            subtitleLabel.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 2),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        ]
        NSLayoutConstraint.activate(singleLineConstraints)
    }

    func configure(title: String, count: Int, subtitle: String? = nil) {
        label.stringValue = title
        countLabel.stringValue = "\(count) \(count == 1 ? "item" : "items")"
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle == nil
        NSLayoutConstraint.deactivate(singleLineConstraints + subtitleConstraints)
        NSLayoutConstraint.activate(subtitle == nil ? singleLineConstraints : subtitleConstraints)
        setAccessibilityLabel(([title] + (subtitle.map { [$0] } ?? []) + [countLabel.stringValue]).joined(separator: ", "))
        toolTip = accessibilityLabel()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
