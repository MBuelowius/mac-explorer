import AppKit
import ExplorerCore
import Quartz

@MainActor
final class FileGalleryPreview: NSView {
    var availability: (URL) throws -> QuickLookPreviewContent.Availability = { try QuickLookPreviewContent.availability(for: $0) }
    var makeContent: (URL, NSView) -> QuickLookPreviewContent? = { QuickLookPreviewContent.native($0, in: $1, clearsItemOnClose: false) }
    var iconForFile: (String) -> NSImage? = { NSWorkspace.shared.icon(forFile: $0) }
    private var preview: QuickLookPreviewContent?
    private let icon = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "Select a file to preview")
    private let information = NSTextField(wrappingLabelWithString: "")
    private let content = NSView()
    private var representedEntry: FileEntry?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.maximumNumberOfLines = 2
        information.textColor = .secondaryLabelColor
        information.font = .systemFont(ofSize: 12)
        icon.imageScaling = .scaleProportionallyUpOrDown
        for child in [content, title, information] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        icon.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(icon)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: title.topAnchor, constant: -16),
            content.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            title.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            information.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            information.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            information.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            information.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            icon.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96)
        ])
        setAccessibilityLabel("File preview")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, let entry = representedEntry {
            representedEntry = nil
            display([entry])
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            let entry = representedEntry
            clearPreview()
            representedEntry = entry
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func display(_ entries: [FileEntry]) {
        guard entries.count == 1, let entry = entries.first else {
            clearPreview()
            icon.image = nil
            title.stringValue = entries.isEmpty ? "Select a file to preview" : "\(entries.count) items selected"
            information.stringValue = ""
            return
        }
        title.stringValue = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        let date = entry.modified.formatted(date: .abbreviated, time: .shortened)
        let size = entry.isDirectory ? nil : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
        information.stringValue = ([entry.kind, size, "Modified \(date)"] + entry.tags.map(\.name)).compactMap { $0 }.joined(separator: " · ")
        guard representedEntry != entry || preview == nil else { return }
        clearPreview()
        toolTip = entry.url.path
        representedEntry = entry
        icon.image = iconForFile(entry.url.path)
        // Avoid triggering cloud downloads merely by moving the selection.
        guard window != nil, !entry.canBrowse, !entry.isSymbolicLink else { return }
        if entry.isPlaceholder {
            information.stringValue += "\nThis file is stored in the cloud."
            return
        }
        do {
            guard try availability(entry.url) == .local else {
                information.stringValue += "\nThis file is stored in the cloud."
                return
            }
        } catch {
            information.stringValue += "\nPreview is unavailable because this file’s cloud availability could not be checked."
            return
        }
        guard let session = makeContent(entry.url, content) else {
            information.stringValue += "\nQuick Look is unavailable for this item."
            return
        }
        self.preview = session
    }

    func clearPreview() {
        let previous = preview
        preview = nil
        previous?.close()
        representedEntry = nil
        toolTip = nil
    }
}
