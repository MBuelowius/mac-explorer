import AppKit
import ExplorerCore
import Quartz

@MainActor
private final class PreviewDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class PreviewEditTagsButton: NSButton {
    let entry: FileEntry
    var isCurrent: () -> Bool = { false }
    var activate: (() -> Void)?

    init(entry: FileEntry) {
        self.entry = entry
        super.init(frame: .zero)
        title = "Edit Tags…"
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        toolTip = "Edit tags for “\(entry.name)”"
        setAccessibilityRole(.button)
        setAccessibilityLabel("Edit tags for “\(entry.name)”")
        setAccessibilityHelp(toolTip)
        target = self
        action = #selector(editTags(_:))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var canActivate: Bool {
        isEnabled && !isHiddenOrHasHiddenAncestor && window != nil && activate != nil && isCurrent()
    }

    override var acceptsFirstResponder: Bool { canActivate }
    override func accessibilityPerformPress() -> Bool {
        guard canActivate else { return false }
        return sendAction(action, to: target)
    }
    @objc private func editTags(_ sender: Any?) {
        guard canActivate else { return }
        activate?()
    }
}

@MainActor
final class FilePreviewPane: NSViewController {
    private final class Surface: NSView {
        var visibilityChanged: (() -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); visibilityChanged?() }
        override func viewDidHide() { super.viewDidHide(); visibilityChanged?() }
        override func viewDidUnhide() { super.viewDidUnhide(); visibilityChanged?() }
    }

    private let dateRenderer: DateLabelRenderer
    private let dateNow: () -> Date
    private(set) var dateTimeFormat: DateTimeFormat
    private var metadataPrefix = ""
    private var metadataSuffix = ""
    private var dateTimer: Timer?
    private(set) var dateClockGeneration: UUID?
    private var observers: [any NSObjectProtocol] = []
    private var datesMayAppear = false
    private var hasDatePresentation = false
    private var isClosed = false
    var presentationAllowed: () -> Bool = { true }
    var dateClockIsRunning: Bool { dateTimer != nil }

    init(dateTimeFormat: DateTimeFormat = .application,
         dateRenderer: DateLabelRenderer = DateLabelRenderer(), dateNow: @escaping () -> Date = Date.init) {
        self.dateTimeFormat = dateTimeFormat
        self.dateRenderer = dateRenderer
        self.dateNow = dateNow
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var onTagsChanged: ((URL) -> Void)?
    var onShowProperties: ((URL) -> Void)?
    var captureTagActivation: ((FileEntry) -> ((FileTag) -> Void)?)?
    var captureTagEdit: ((FileEntry) -> (() -> Void)?)?
    private let tagsView = PreviewTagsView()
    private var selectionStack: NSStackView?
    private var editTagsButton: PreviewEditTagsButton?
    private var hasTagSelection = false
    private var tagBinding = UUID()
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
        let surface = Surface()
        surface.visibilityChanged = { [weak self] in self?.synchronizeDateClock() }
        view = surface
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let window = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, window === self.view.window else { return }
                    if name == NSWindow.willCloseNotification { self.closePresentation() }
                    else { self.synchronizeDateClock() }
                }
            })
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let document = PreviewDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        view.addSubview(scroll)
        let stack = NSStackView(views: [titleField, content, message, consent, metadata, tagsView, properties])
        selectionStack = stack
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        titleField.font = .systemFont(ofSize: 15, weight: .semibold)
        titleField.isSelectable = true; metadata.isSelectable = true
        metadata.textColor = .secondaryLabelColor
        consent.target = self; consent.action = #selector(allowPreview)
        properties.target = self; properties.action = #selector(showProperties)
        content.isHidden = true; consent.isHidden = true; properties.isHidden = true; tagsView.isHidden = true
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
        for child in [titleField, content, message, metadata, tagsView] {
            child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        view.setAccessibilityLabel("Preview pane")
    }

    func updateSelection(_ entries: [FileEntry]) {
        loadViewIfNeeded()
        let focusWindow = tagEditFocusWindow(for: entries.count == 1 ? entries.first : nil)
        clearPreview()
        consentURL = nil
        entry = entries.count == 1 ? entries.first : nil
        hasTagSelection = entry != nil && !isClosed
        refreshTagActivation()
        restoreTagEditFocus(in: focusWindow)
        consent.isHidden = true; properties.isHidden = entry == nil
        message.isHidden = false
        guard let entry else {
            titleField.stringValue = entries.isEmpty ? "Select a file to preview" : "\(entries.count) items selected"
            metadata.stringValue = ""; message.stringValue = "Select one item to see its preview and details."
            return
        }
        hasDatePresentation = true
        titleField.stringValue = entry.name
        metadataPrefix = [
            "Kind: \(entry.kind)",
            "Size: \(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))"
        ].joined(separator: "\n")
        metadataSuffix = "Location: \(entry.url.path)\nTags:"
        refreshDateLabels()
        synchronizeDateClock()
        renderPreview()
    }

    func refreshTagActivation() {
        guard hasTagSelection, !isClosed, let entry else { return }
        tagBinding = UUID()
        let binding = tagBinding
        let focusWindow = tagEditFocusWindow(for: entry)
        removeEditTagsButton()
        let activate = captureTagActivation?(entry)
        tagsView.isHidden = false
        tagsView.configure(tags: entry.tags, activate: activate.map { action in
            { [weak self] tag in
                guard let self, !self.isClosed, self.hasTagSelection, self.tagBinding == binding,
                      self.entry == entry, let window = self.view.window,
                      self.tagsView.window === window, self.tagsView.isDescendant(of: self.view),
                      !self.view.isHiddenOrHasHiddenAncestor, self.presentationAllowed() else { return }
                action(tag)
            }
        })
        guard let stack = selectionStack else { return }
        let button = PreviewEditTagsButton(entry: entry)
        let originatingWindow = view.window
        let edit = captureTagEdit?(entry)
        button.isEnabled = edit != nil
        button.isCurrent = { [weak self, weak button, weak originatingWindow] in
            guard let self, let button, let originatingWindow,
                  !self.isClosed, self.hasTagSelection, self.tagBinding == binding,
                  self.editTagsButton === button, self.entry == entry,
                  self.view.window === originatingWindow, button.window === originatingWindow,
                  button.superview === self.selectionStack, button.isDescendant(of: self.view), !self.view.isHiddenOrHasHiddenAncestor,
                  self.presentationAllowed() else { return false }
            return true
        }
        button.activate = edit
        editTagsButton = button
        stack.insertArrangedSubview(button, at: stack.arrangedSubviews.firstIndex(of: properties)!)
        restoreTagEditFocus(in: focusWindow)
    }

    private func tagEditFocusWindow(for entry: FileEntry?) -> NSWindow? {
        guard let button = editTagsButton, button.entry == entry,
              let window = button.window, window.firstResponder === button,
              window.attachedSheet == nil else { return nil }
        return window
    }

    private func restoreTagEditFocus(in window: NSWindow?) {
        guard let window, window.attachedSheet == nil, let button = editTagsButton,
              button.window === window, button.acceptsFirstResponder else { return }
        window.makeFirstResponder(button)
    }

    private func removeEditTagsButton() {
        guard let button = editTagsButton else { return }
        editTagsButton = nil
        selectionStack?.removeArrangedSubview(button)
        button.removeFromSuperview()
    }

    private func clearTagActivation() {
        hasTagSelection = false
        tagBinding = UUID()
        removeEditTagsButton()
        tagsView.configure(tags: [], activate: nil)
        tagsView.isHidden = true
    }

    func setDateTimeFormat(_ format: DateTimeFormat) {
        guard dateTimeFormat != format else { return }
        stopDateClock()
        dateTimeFormat = format
        refreshDateLabels()
        synchronizeDateClock()
    }

    private func refreshDateLabels() {
        guard isViewLoaded, let entry else { return }
        let snapshot = dateRenderer.snapshot(format: dateTimeFormat, now: dateNow())
        metadata.stringValue = metadataPrefix + "\nCreated: " + snapshot.longString(from: entry.created)
            + "\nModified: " + snapshot.longString(from: entry.modified) + "\n" + metadataSuffix
    }

    private var dateClockEligible: Bool {
        guard !isClosed, datesMayAppear, hasDatePresentation, entry != nil, dateTimeFormat == .application,
              isViewLoaded, !view.isHiddenOrHasHiddenAncestor, presentationAllowed(), let window = view.window,
              window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) else { return false }
        return window.tabGroup.map { $0.selectedWindow === window } ?? true
    }

    func dateClockTick(generation: UUID) {
        guard dateClockGeneration == generation else { return }
        guard dateClockEligible else { stopDateClock(); return }
        refreshDateLabels()
    }

    private func stopDateClock() {
        dateClockGeneration = nil
        dateTimer?.invalidate()
        dateTimer = nil
    }

    func synchronizeDateClock() {
        guard dateClockEligible else { stopDateClock(); return }
        guard dateTimer == nil else { return }
        refreshDateLabels()
        let generation = UUID()
        dateClockGeneration = generation
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dateClockTick(generation: generation) }
        }
        dateTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func closePresentation() {
        isClosed = true
        clearTagActivation()
        stopDateClock()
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
        hasDatePresentation = false
        clearTagActivation()
        suspendPreview()
    }
    private func suspendPreview() {
        stopDateClock()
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
    override func viewDidAppear() {
        super.viewDidAppear()
        datesMayAppear = true
        refreshTagActivation()
        synchronizeDateClock()
        renderPreview()
    }
    override func viewDidDisappear() {
        super.viewDidDisappear()
        datesMayAppear = false
        tagBinding = UUID()
        suspendPreview()
    }

    isolated deinit {
        dateTimer?.invalidate()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
