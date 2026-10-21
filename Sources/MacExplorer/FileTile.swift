import AppKit
import ExplorerCore

@MainActor
final class FileTile: NSCollectionViewItem {
    private let metadata = NSTextField(labelWithString: "")
    private var iconWidth: NSLayoutConstraint!
    private var iconHeight: NSLayoutConstraint!

    override func loadView() {
        view = NSView()
        let icon = FileThumbnail()
        let title = NSTextField(wrappingLabelWithString: "")
        title.maximumNumberOfLines = 2
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingMiddle
        metadata.font = .systemFont(ofSize: 11)
        metadata.textColor = .secondaryLabelColor
        metadata.maximumNumberOfLines = 2
        metadata.lineBreakMode = .byTruncatingTail
        for child in [icon, title, metadata] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        imageView = icon
        textField = title
        iconWidth = icon.widthAnchor.constraint(equalToConstant: 48)
        iconHeight = icon.heightAnchor.constraint(equalToConstant: 48)
        NSLayoutConstraint.activate([
            iconWidth, iconHeight,
            icon.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            metadata.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            metadata.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            metadata.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4)
        ])
    }

    func configure(_ entry: FileEntry, size: CGFloat) {
        iconWidth.constant = size
        iconHeight.constant = size
        textField?.stringValue = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        metadata.stringValue = entry.kind + (entry.isDirectory ? "" : "\n" + ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
        (imageView as? FileThumbnail)?.display(entry, size: size)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        (imageView as? FileThumbnail)?.cancel()
    }

    override var isSelected: Bool {
        didSet {
            textField?.drawsBackground = isSelected
            textField?.backgroundColor = isSelected ? .selectedContentBackgroundColor : .clear
            textField?.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
        }
    }
}
