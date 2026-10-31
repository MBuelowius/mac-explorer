import AppKit
import ExplorerCore
import Darwin

@MainActor
private final class PropertiesPageStack: NSStackView {
    // A short scroll document must share the clip view's top origin.
    override var isFlipped: Bool { true }
}

@MainActor
private final class PropertiesSurface: NSView {
    var visibilityChanged: (() -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); visibilityChanged?() }
    override func viewDidHide() { super.viewDidHide(); visibilityChanged?() }
    override func viewDidUnhide() { super.viewDidUnhide(); visibilityChanged?() }
}

// Native translation of Files Community properties pages (MIT); macOS fields replace Windows-only settings.
@MainActor
final class FileProperties: NSViewController, NSTextFieldDelegate {
    let url: URL
    var onTagsChanged: ((URL) -> Void)?
    private var stack = NSStackView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let size = NSTextField(labelWithString: "")
    private let tags = NSTokenField()
    private let permissions = NSTextField(labelWithString: "")
    private var permissionChecks: [(NSButton, Int)] = []
    private let comparisonFile = NSTextField(wrappingLabelWithString: "No comparison file selected")
    private let pages = NSTabView()
    private let expected = NSTextField(string: "")
    private var hashRows: [PropertiesHashRow] = []
    private var comparisonSelection: UUID?
    private var comparisonPanel: NSOpenPanel?
    typealias TagSubmit = @MainActor (TagEditSession, [TagChange], @escaping @MainActor (String?) -> Void) -> Bool
    private let tagSession: TagEditSession?
    private let tagIsCurrent: @MainActor () -> Bool
    private let tagSubmit: TagSubmit?
    private let tagError: String?
    private var tagApplyButton: NSButton?
    private var tagEditAccepted = false
    private var tagsClosed = false
    private var permissionSnapshot: FilePermissionSnapshot?
    private var sizeWork: Task<Int64, Error>?
    private var sizePresentation: Task<Void, Never>?
    private let dateRenderer: DateLabelRenderer
    private let dateNow: () -> Date
    private let readDetails: (URL) throws -> URLResourceValues
    private var dateFields: [(date: Date, field: NSTextField)] = []
    private(set) var dateTimeFormat: DateTimeFormat
    private var dateTimer: Timer?
    private(set) var dateClockGeneration: UUID?
    private var dateWindowObservers: [any NSObjectProtocol] = []
    private var datesMayAppear = false
    var dateClockIsRunning: Bool { dateTimer != nil }

    init(url: URL, dateTimeFormat: DateTimeFormat = .application,
         dateRenderer: DateLabelRenderer = DateLabelRenderer(), dateNow: @escaping () -> Date = Date.init,
         tagSession: TagEditSession? = nil, tagIsCurrent: @escaping @MainActor () -> Bool = { false },
         tagSubmit: TagSubmit? = nil, tagError: String? = nil,
         readDetails: @escaping (URL) throws -> URLResourceValues = {
             try $0.resourceValues(forKeys: [.contentAccessDateKey, .fileAllocatedSizeKey, .isHiddenKey,
                                            .isReadableKey, .isWritableKey, .isExecutableKey, .typeIdentifierKey, .volumeNameKey])
         }) {
        self.url = url
        self.tagSession = tagSession
        self.tagIsCurrent = tagIsCurrent
        self.tagSubmit = tagSubmit
        self.tagError = tagError
        self.dateTimeFormat = dateTimeFormat
        self.dateRenderer = dateRenderer
        self.dateNow = dateNow
        self.readDetails = readDetails
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let surface = PropertiesSurface()
        surface.visibilityChanged = { [weak self] in self?.synchronizeDateClock() }
        view = surface
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            dateWindowObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let window = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, window === self.view.window else { return }
                    if name == NSWindow.willCloseNotification {
                        self.datesMayAppear = false
                        self.stopDateClock()
                    } else { self.synchronizeDateClock() }
                }
            })
        }
        pages.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pages)
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        let done = NSButton(title: "Done", target: self, action: #selector(closeProperties))
        done.keyEquivalent = "\r"
        done.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(done)
        NSLayoutConstraint.activate([
            pages.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            pages.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            pages.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            pages.bottomAnchor.constraint(equalTo: done.topAnchor, constant: -12),
            done.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            done.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            status.trailingAnchor.constraint(equalTo: done.leadingAnchor, constant: -12),
            status.centerYAnchor.constraint(equalTo: done.centerYAnchor)
        ])
        page("General")
        do {
            // FileEntry also reads Finder tags before admission; General needs only these values.
            let metadata = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey,
                .contentModificationDateKey, .creationDateKey, .localizedTypeDescriptionKey])
            let entry = (name: url.lastPathComponent, isDirectory: metadata.isDirectory ?? false,
                isSymbolicLink: metadata.isSymbolicLink ?? false, size: Int64(metadata.fileSize ?? 0),
                created: metadata.creationDate ?? .distantPast, modified: metadata.contentModificationDate ?? .distantPast,
                kind: metadata.localizedTypeDescription ?? (metadata.isDirectory == true ? "Folder" : "File"))
            title = "\(entry.name) Info"
            fileHeader(entry.name)
            heading("General")
            value("Kind", entry.kind)
            value("Location", url.path)
            button("Copy Location", #selector(copyLocation))
            dateValue("Created", entry.created)
            dateValue("Modified", entry.modified)
            add(size)
            size.stringValue = entry.isDirectory ? "Size: not calculated" : "Size: \(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)) (\(entry.size) bytes)"
            if entry.isDirectory {
                button("Calculate Folder Size", #selector(calculateSize))
                button("Cancel Size Calculation", #selector(cancelSize))
            }
            heading("Finder Tags")
            tags.objectValue = tagSession?.snapshots.first?.tags.map(\.name) ?? []
            tags.isEnabled = tagSession != nil && tagIsCurrent()
            tags.tokenizingCharacterSet = CharacterSet(charactersIn: ",")
            tags.placeholderString = "Add tags separated by commas"
            tags.setAccessibilityLabel("Finder tags")
            add(tags)
            tagApplyButton = button("Apply Tags", #selector(applyTags))
            tagApplyButton?.isEnabled = tags.isEnabled
            if tagSession == nil {
                add(NSTextField(wrappingLabelWithString: tagError ?? "Tag editing requires a prepared selection from an owning Files window."))
            }
            page("Security")
            heading("Permissions")
            do {
                let snapshot = try FilePermissionSnapshot(url: url)
                permissionSnapshot = snapshot
                value("Owner", getpwuid(snapshot.ownerID).map { String(cString: $0.pointee.pw_name) } ?? String(snapshot.ownerID))
                value("Group", getgrgid(snapshot.groupID).map { String(cString: $0.pointee.gr_name) } ?? String(snapshot.groupID))
                permissions.stringValue = String(format: "%03o", snapshot.mode & 0o777)
            } catch {
                permissions.stringValue = "Unavailable"
                status.stringValue = error.localizedDescription
            }
            permissions.setAccessibilityLabel("POSIX permissions in octal")
            permissionGrid(enabled: permissionSnapshot != nil)
            value("Mode", "Only the read, write and execute bits change when you apply. ACLs and special mode bits are preserved.")
            add(permissions)
            let apply = button("Apply Permissions", #selector(applyPermissions))
            apply.isEnabled = permissionSnapshot != nil
            if entry.isSymbolicLink { value("Permissions", "Symbolic link permissions cannot be edited here.") }
            page("Details")
            heading("File System")
            let details = try readDetails(url)
            value("Name extension", url.pathExtension.isEmpty ? "None" : url.pathExtension)
            value("Content type", details.typeIdentifier ?? "Unknown")
            value("Volume", details.volumeName ?? "Unknown")
            if let bytes = details.fileAllocatedSize { value("Size on disk", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
            if let accessed = details.contentAccessDate { dateValue("Accessed", accessed) }
            value("Hidden", details.isHidden == true ? "Yes" : "No")
            value("Current access", "Read: \(details.isReadable == true ? "Yes" : "No"), Write: \(details.isWritable == true ? "Yes" : "No"), Execute: \(details.isExecutable == true ? "Yes" : "No")")
            if entry.isSymbolicLink {
                page("Link")
                heading("Link Target")
                value("Target", try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
                value("Resolved location", url.resolvingSymlinksInPath().path)
                button("Reveal Target", #selector(revealTarget))
            }
            if !entry.isDirectory && !entry.isSymbolicLink {
                page("Hashes")
                heading("Compare Checksums")
                expected.placeholderString = "Enter a hexadecimal checksum to compare"
                expected.setAccessibilityLabel("Expected checksum")
                expected.delegate = self
                add(expected)
                button("Compare Checksum", #selector(compareHashes))
                button("Compare File…", #selector(chooseComparisonFile))
                comparisonFile.isSelectable = true
                add(comparisonFile)
                value("Algorithms", "Compute compares against the entered checksum. Select a comparison file, then choose Compare File in an algorithm row. Selecting a file does not calculate checksums. These actions ask before downloading recognized iCloud placeholders.")
                for algorithm in FilesUI.algorithms {
                    let row = PropertiesHashRow(url: url, algorithm: algorithm)
                    hashRows.append(row); add(row)
                    let divider = NSBox(); divider.boxType = .separator; add(divider)
                }
                if hashRows.isEmpty { value("Unavailable", "No checksum algorithms were loaded.") }
            }
        } catch { status.stringValue = error.localizedDescription }
        pages.selectTabViewItem(at: 0)
    }

    // Native pages follow the upstream properties navigation, with macOS-specific fields.
    private func page(_ title: String) {
        let item = NSTabViewItem(identifier: title); item.label = title
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true
        stack = PropertiesPageStack()
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        item.view = scroll; pages.addTabViewItem(item)
    }
    @objc private func revealTarget() {
        NSWorkspace.shared.activateFileViewerSelecting([url.resolvingSymlinksInPath()])
    }
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField === expected else { return }
        hashRows.forEach { $0.compare("") }
    }

    @objc private func compareHashes() {
        hashRows.forEach { $0.compare(expected.stringValue) }
    }

    private func add(_ child: NSView) {
        stack.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
    }
    private func heading(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .semibold); add(label)
    }
    private func fileHeader(_ fileName: String) {
        let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: url.path))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let name = NSTextField(wrappingLabelWithString: fileName)
        name.font = .systemFont(ofSize: 18, weight: .semibold)
        name.isSelectable = true
        let header = NSStackView(views: [icon, name]); header.spacing = 12
        add(header)
    }
    @discardableResult private func value(_ name: String, _ value: String) -> NSTextField {
        let label = NSTextField(labelWithString: name)
        label.textColor = .secondaryLabelColor
        label.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let field = NSTextField(wrappingLabelWithString: value)
        field.isSelectable = true
        field.setAccessibilityLabel(name)
        let row = NSStackView(views: [label, field])
        row.alignment = .firstBaseline; row.spacing = 12
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        add(row)
        return field
    }
    private func dateValue(_ name: String, _ date: Date) {
        let text = dateRenderer.snapshot(format: dateTimeFormat, now: dateNow()).string(from: date)
        let field = value(name, text)
        field.toolTip = text
        dateFields.append((date, field))
    }
    func setDateTimeFormat(_ format: DateTimeFormat) {
        guard dateTimeFormat != format else { return }
        dateTimeFormat = format
        refreshDateLabels()
        synchronizeDateClock()
    }
    private func refreshDateLabels() {
        let snapshot = dateRenderer.snapshot(format: dateTimeFormat, now: dateNow())
        for (date, field) in dateFields {
            let text = snapshot.string(from: date)
            if field.stringValue != text {
                let editor = field.currentEditor() as? NSTextView
                let selection = editor?.selectedRange()
                field.stringValue = text
                if let selection {
                    let start = min(selection.location, (text as NSString).length)
                    editor?.setSelectedRange(NSRange(location: start, length: min(selection.length, (text as NSString).length - start)))
                }
            }
            field.toolTip = text
        }
    }
    private var dateClockEligible: Bool {
        guard datesMayAppear, dateTimeFormat == .application, !dateFields.isEmpty, isViewLoaded,
              !view.isHiddenOrHasHiddenAncestor, let window = view.window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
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
    private func synchronizeDateClock() {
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
    override func viewDidAppear() {
        super.viewDidAppear()
        datesMayAppear = true
        synchronizeDateClock()
    }
    private func permissionGrid(enabled: Bool) {
        let grid = NSGridView()
        grid.rowSpacing = 10; grid.columnSpacing = 20
        grid.addRow(with: [NSTextField(labelWithString: "Access"), NSTextField(labelWithString: "Read"), NSTextField(labelWithString: "Write"), NSTextField(labelWithString: "Execute")])
        for (name, shift) in [("Owner", 6), ("Group", 3), ("Everyone", 0)] {
            var cells: [NSView] = [NSTextField(labelWithString: name)]
            for (title, bit) in [("Read", 4), ("Write", 2), ("Execute", 1)] {
                let mask = bit << shift
                let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(permissionChanged))
                check.setAccessibilityLabel("\(name) \(title.lowercased()) permission")
                check.state = (permissionSnapshot?.mode ?? 0) & mask != 0 ? .on : .off
                check.isEnabled = enabled
                permissionChecks.append((check, mask)); cells.append(check)
            }
            grid.addRow(with: cells)
        }
        stack.addArrangedSubview(grid)
    }
    @objc private func permissionChanged() {
        let mode = permissionChecks.reduce(0) { $0 | ($1.0.state == .on ? $1.1 : 0) }
        permissions.stringValue = String(format: "%03o", mode)
    }
    @objc private func chooseComparisonFile() {
        hashRows.forEach { $0.cancel() }
        cancelComparisonSelection()
        guard let window = view.window else { return }
        let panel = Self.checksumComparisonPanel()
        let selection = UUID()
        comparisonSelection = selection; comparisonPanel = panel
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.comparisonSelection == selection else { return }
            self.comparisonSelection = nil; self.comparisonPanel = nil
            guard response == .OK, let selected = panel.url else { return }
            self.comparisonFile.stringValue = selected.path
            self.hashRows.forEach { $0.setComparisonFile(selected) }
        }
    }
    static func checksumComparisonPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        // NSOpenPanel otherwise downloads a selected non-local iCloud file itself.
        panel.canDownloadUbiquitousContents = false
        panel.prompt = "Choose Comparison File"
        return panel
    }
    private func cancelComparisonSelection() {
        comparisonSelection = nil
        comparisonPanel?.cancel(nil); comparisonPanel = nil
    }
    @discardableResult private func button(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        stack.addArrangedSubview(button); return button
    }
    private func copy(_ string: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(string, forType: .string)
    }
    @objc private func closeProperties() {
        cancelOperations()
        guard let window = view.window else { return }
        if let parent = window.sheetParent { parent.endSheet(window); window.orderOut(nil) }
        else { window.performClose(nil) }
    }
    @objc private func copyLocation() { copy(url.path) }
    @objc func applyTags() {
        guard !tagsClosed, !tagEditAccepted, let session = tagSession, let tagSubmit, tagIsCurrent() else {
            status.stringValue = "Tag selection changed. Reopen Properties to edit tags."
            return
        }
        tags.validateEditing()
        let changes = session.replacingCommonTags(tags.objectValue as? [String] ?? [], knownTags: session.commonTags)
        tagEditAccepted = true
        tags.isEnabled = false
        tagApplyButton?.isEnabled = false
        let accepted = tagSubmit(session, changes) { [weak self] message in
            guard let self, !self.tagsClosed, self.tagIsCurrent() else { return }
            self.status.stringValue = message ?? "Tags saved. Reopen Properties before another tag edit."
            if message == nil { self.onTagsChanged?(self.url) }
        }
        if !accepted {
            tagEditAccepted = false
            tags.isEnabled = true
            tagApplyButton?.isEnabled = true
            status.stringValue = "Another operation is running. Try Apply Tags again when it finishes."
        }
    }
    @objc private func applyPermissions() {
        guard let snapshot = permissionSnapshot else {
            status.stringValue = "Permissions are unavailable. Reopen Properties to check the current permissions."; return
        }
        let text = permissions.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 3, text.allSatisfy({ "01234567".contains($0) }), let mode = Int(text, radix: 8) else {
            status.stringValue = "Enter exactly three octal digits (000–777)."; return
        }
        do {
            let updated = try snapshot.applying(mode: mode)
            permissionSnapshot = updated
            permissions.stringValue = String(format: "%03o", updated.mode & 0o777)
            for (check, mask) in permissionChecks { check.state = updated.mode & mask != 0 ? .on : .off }
            status.stringValue = "Permissions saved."
        } catch { status.stringValue = error.localizedDescription }
    }
    @objc private func calculateSize() {
        cancelSize()
        size.stringValue = "Size: calculating…"
        let url = url
        let work = Task.detached(priority: .utility) { try Self.folderSize(url) }
        sizeWork = work
        sizePresentation = Task { [weak self] in
            do {
                let bytes = try await work.value
                guard !Task.isCancelled else { return }
                self?.size.stringValue = "Size: \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) (\(bytes) bytes)"
            } catch { if !Task.isCancelled { self?.size.stringValue = "Size: \(error.localizedDescription)" } }
        }
    }
    private nonisolated static func folderSize(_ url: URL) throws -> Int64 {
        let manager = FileManager()
        var failure: Error?
        guard let enumerator = manager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], errorHandler: { _, error in failure = error; return false }) else { throw CocoaError(.fileReadUnknown) }
        var total: Int64 = 0
        for case let child as URL in enumerator {
            try Task.checkCancellation()
            let values = try child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            if values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
        }
        if let failure { throw failure }
        return total
    }
    @objc private func cancelSize() {
        sizePresentation?.cancel(); sizeWork?.cancel(); sizePresentation = nil; sizeWork = nil
        size.stringValue = "Size calculation stopped."
    }
    isolated deinit {
        dateTimer?.invalidate()
        for observer in dateWindowObservers { NotificationCenter.default.removeObserver(observer) }
        sizeWork?.cancel(); sizePresentation?.cancel()
    }
    func cancelOperations() {
        tagsClosed = true
        datesMayAppear = false
        stopDateClock()
        cancelSize(); cancelComparisonSelection(); hashRows.forEach { $0.cancel() }
    }
    override func viewDidDisappear() { super.viewDidDisappear(); cancelOperations() }
}

@MainActor
final class FilePropertiesWindowController: NSWindowController, NSWindowDelegate {
    let properties: FileProperties

    init(url: URL, dateTimeFormat: DateTimeFormat = .application,
         tagSession: TagEditSession? = nil, tagIsCurrent: @escaping @MainActor () -> Bool = { false },
         tagSubmit: FileProperties.TagSubmit? = nil, tagError: String? = nil,
         onTagsChanged: ((URL) -> Void)? = nil) {
        properties = FileProperties(url: url, dateTimeFormat: dateTimeFormat, tagSession: tagSession,
            tagIsCurrent: tagIsCurrent, tagSubmit: tagSubmit, tagError: tagError)
        properties.onTagsChanged = onTagsChanged
        let window = NSWindow(contentViewController: properties)
        super.init(window: window)
        window.title = "\(url.lastPathComponent) Info"
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 560, height: 700))
        window.contentMinSize = NSSize(width: 520, height: 420)
        window.delegate = self
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func presentSheet(on parent: NSWindow) {
        guard let window else { return }
        parent.beginSheet(window)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        properties.cancelOperations()
        if let parent = sender.sheetParent { parent.endSheet(sender) }
        return true
    }
    func windowWillClose(_ notification: Notification) { properties.cancelOperations() }
}
