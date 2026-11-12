import AppKit
import ExplorerCore
import Quartz

@MainActor
private final class PreviewDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class FilePreviewPane: NSViewController {
    var onTagsChanged: ((URL) -> Void)?
    var onShowProperties: ((URL) -> Void)?
    private let titleField = NSTextField(wrappingLabelWithString: "Select a file to preview")
    private let metadata = NSTextField(wrappingLabelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let content = NSView()
    private let consent = NSButton(title: "Download and Preview", target: nil, action: nil)
    private let properties = NSButton(title: "Show Properties", target: nil, action: nil)
    var availability: (URL) throws -> QuickLookPreviewContent.Availability = { try QuickLookPreviewContent.availability(for: $0) }
    var makeContent: (URL, NSView) -> QuickLookPreviewContent? = { QuickLookPreviewContent.native($0, in: $1) }
    private var preview: QuickLookPreviewContent?
    private var entry: FileEntry?
    private var consentURL: URL?
    private var propertiesWindow: FilePropertiesWindowController?

    override func loadView() {
        view = NSView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let document = PreviewDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        view.addSubview(scroll)
        let stack = NSStackView(views: [titleField, content, message, consent, metadata, properties])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        titleField.font = .systemFont(ofSize: 15, weight: .semibold)
        titleField.isSelectable = true; metadata.isSelectable = true
        metadata.textColor = .secondaryLabelColor
        consent.target = self; consent.action = #selector(allowPreview)
        properties.target = self; properties.action = #selector(showProperties)
        content.isHidden = true; consent.isHidden = true; properties.isHidden = true
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16),
            content.heightAnchor.constraint(equalToConstant: 260)
        ])
        for child in [titleField, content, message, metadata] {
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        view.setAccessibilityLabel("Preview pane")
    }

    func updateSelection(_ entries: [FileEntry]) {
        loadViewIfNeeded()
        clearPreview()
        consentURL = nil
        entry = entries.count == 1 ? entries.first : nil
        consent.isHidden = true; properties.isHidden = entry == nil
        message.isHidden = false
        guard let entry else {
            titleField.stringValue = entries.isEmpty ? "Select a file to preview" : "\(entries.count) items selected"
            metadata.stringValue = ""; message.stringValue = "Select one item to see its preview and details."
            return
        }
        titleField.stringValue = entry.name
        metadata.stringValue = [
            "Kind: \(entry.kind)",
            "Size: \(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))",
            "Created: \(entry.created.formatted(date: .abbreviated, time: .shortened))",
            "Modified: \(entry.modified.formatted(date: .abbreviated, time: .shortened))",
            "Location: \(entry.url.path)",
            "Tags: \(entry.tags.isEmpty ? "None" : entry.tags.map(\.name).joined(separator: ", "))"
        ].joined(separator: "\n")
        renderPreview()
    }

    private func renderPreview() {
        releasePreview()
        guard let entry else { return }
        message.isHidden = false
        if entry.isSymbolicLink {
            message.stringValue = "Preview is unavailable for symbolic links. Open Properties to inspect this item."
            return
        }
        if entry.isDirectory {
            message.stringValue = "Folder selected. Open Properties to calculate its contents size."
            return
        }
        if entry.isPlaceholder && consentURL != entry.url {
            message.stringValue = "This file is stored in the cloud. Previewing it may download its contents."
            consent.isHidden = false
            return
        }
        consent.isHidden = true
        guard view.window != nil else { message.stringValue = "Preview appears when this pane is visible."; return }
        do {
            let fresh = try availability(entry.url)
            if fresh == .downloadRequired && consentURL != entry.url {
                message.stringValue = "This file is stored in the cloud. Previewing it may download its contents."
                consent.isHidden = false
                return
            }
        } catch {
            consentURL = nil
            message.stringValue = "Preview is unavailable because this file’s cloud availability could not be checked."
            return
        }
        content.isHidden = false
        guard let session = makeContent(entry.url, content) else {
            content.isHidden = true
            message.stringValue = "Quick Look is unavailable for this item."; return
        }
        self.preview = session
        message.stringValue = ""
        message.isHidden = true
    }
    @objc private func allowPreview() {
        guard view.window != nil, let entry else { return }
        consentURL = entry.url
        renderPreview()
    }
    @objc private func showProperties() {
        guard let entry else { return }
        if let onShowProperties { onShowProperties(entry.url); return }
        let host = FilePropertiesWindowController(url: entry.url, onTagsChanged: { [weak self] url in
            self?.onTagsChanged?(url)
            if let refreshed = try? FileEntry(url: url), self?.entry?.url == url { self?.updateSelection([refreshed]) }
        })
        propertiesWindow = host; host.showWindow(nil)
    }
    func clearPreview() {
        consentURL = nil
        consent.isHidden = true
        releasePreview()
    }
    private func releasePreview() {
        content.isHidden = true
        guard let preview else { return }
        self.preview = nil
        // This pane owns teardown; window closure must not close Quick Look twice.
        preview.close()
    }
    override func viewDidAppear() { super.viewDidAppear(); renderPreview() }
    override func viewDidDisappear() { super.viewDidDisappear(); clearPreview(); consentURL = nil }
}
