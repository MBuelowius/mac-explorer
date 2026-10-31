import AppKit
import ExplorerCore

@MainActor
class ScopedTagActivationView: NSView {
    var activate: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { activate?() }
        return accepted
    }
    override func mouseDown(with event: NSEvent) {
        activate?()
        window?.makeFirstResponder(self)
    }
}

@MainActor
private final class ScopedTagDocument: ScopedTagActivationView {
    override var isFlipped: Bool { true }
}

@MainActor
final class ScopedTagActivationTextField: NSTextField {
    var activate: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { activate?() }
        return accepted
    }
    override func mouseDown(with event: NSEvent) {
        activate?()
        super.mouseDown(with: event)
    }
}

@MainActor
private final class ScopedTagTable: NSTableView {
    var activate: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { activate?() }
        return accepted
    }
    override func mouseDown(with event: NSEvent) {
        activate?()
        super.mouseDown(with: event)
    }
}

@MainActor
private final class ScopedTagURLCell: NSTableCellView {
    let name = NSTextField(wrappingLabelWithString: "")
    let path = NSTextField(wrappingLabelWithString: "")
    override var isFlipped: Bool { true }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            name.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .labelColor
            path.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        name.font = .systemFont(ofSize: 13)
        path.font = .systemFont(ofSize: 11)
        path.textColor = .secondaryLabelColor
        for field in [name, path] {
            field.lineBreakMode = .byCharWrapping
            field.maximumNumberOfLines = 0
            field.setAccessibilityElement(false)
            addSubview(field)
        }
        textField = name
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic scoped tag row") }

    func display(_ url: URL) {
        name.stringValue = url.lastPathComponent
        path.stringValue = url.path
        toolTip = url.path
        setAccessibilityLabel(url.lastPathComponent)
        setAccessibilityValue(url.path)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(1, bounds.width - 16)
        let nameHeight = Self.height(name.stringValue, font: name.font!, width: width)
        name.frame = NSRect(x: 8, y: 4, width: width, height: nameHeight)
        path.frame = NSRect(x: 8, y: name.frame.maxY + 2, width: width,
                            height: Self.height(path.stringValue, font: path.font!, width: width))
    }

    static func height(_ text: String, font: NSFont, width: CGFloat,
                       lineBreakMode: NSLineBreakMode = .byCharWrapping) -> CGFloat {
        let cell = NSTextFieldCell(textCell: text)
        cell.font = font
        cell.wraps = true
        cell.isScrollable = false
        cell.usesSingleLineMode = false
        cell.lineBreakMode = lineBreakMode
        return ceil(cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: max(1, width),
                                                  height: .greatestFiniteMagnitude)).height) + 2
    }

    static func height(for url: URL, width: CGFloat) -> CGFloat {
        10 + height(url.lastPathComponent, font: .systemFont(ofSize: 13), width: width - 16)
            + height(url.path, font: .systemFont(ofSize: 11), width: width - 16)
    }
}

/// Reusable native presentation. Rendering and selection never start queries or open URLs.
@MainActor
final class ScopedTagResultsView: ScopedTagActivationView, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var state = ScopedTagResults()
    var selectionChanged: ((ScopedTagResults.Request, Set<URL>) -> Void)?

    private let resultTable = ScopedTagTable()
    var table: NSTableView { resultTable }
    let scroll = NSScrollView()
    let tagField = ScopedTagActivationTextField(wrappingLabelWithString: "")
    let rootsField = ScopedTagActivationTextField(wrappingLabelWithString: "")
    let statusField = ScopedTagActivationTextField(wrappingLabelWithString: "")
    let coverageField = ScopedTagActivationTextField(wrappingLabelWithString: "")
    private let document = ScopedTagDocument()
    private var applyingState = false
    private var rowWidth: CGFloat = 0
    private var urls: [URL] { state.result?.urls ?? [] }

    private static let indexingLimit = "Search covers indexed items in the selected folders. Indexing, permissions and excluded locations can omit matches."

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        resultTable.activate = { [weak self] in self?.activate?() }
        document.activate = { [weak self] in self?.activate?() }
        for field in [tagField, rootsField, statusField, coverageField] {
            field.activate = { [weak self] in self?.activate?() }
        }
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        // One scroller keeps long scope/status text reachable even in a narrow pane.
        scroll.documentView = document
        addSubview(scroll)

        for (field, label) in [(tagField, "Tag"), (rootsField, "Selected folders"),
                               (statusField, "Search status"), (coverageField, "Search coverage")] {
            field.font = .systemFont(ofSize: 13)
            field.lineBreakMode = .byCharWrapping
            field.maximumNumberOfLines = 0
            field.isSelectable = true
            field.setAccessibilityLabel(label)
            document.addSubview(field)
        }
        tagField.font = .systemFont(ofSize: 13, weight: .semibold)
        statusField.lineBreakMode = .byWordWrapping
        coverageField.lineBreakMode = .byWordWrapping
        coverageField.textColor = .secondaryLabelColor

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("url"))
        column.title = "Name and full path"
        column.isEditable = false
        column.minWidth = 1
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.intercellSpacing = .zero
        table.backgroundColor = .textBackgroundColor
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.unregisterDraggedTypes()
        table.focusRingType = .default
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Scoped tag results")
        table.setAccessibilityHelp(Self.indexingLimit)
        document.addSubview(table)
        display(state)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic scoped tag results") }

    func display(_ state: ScopedTagResults) {
        applyingState = true
        defer { applyingState = false }
        self.state = state
        tagField.stringValue = state.request.map { "Tag: \($0.tag)" } ?? ""
        rootsField.stringValue = state.request.map {
            "Selected folders:\n" + $0.roots.map(\.path).joined(separator: "\n")
        } ?? ""
        statusField.textColor = .labelColor
        var coverage = [Self.indexingLimit]
        coverageField.toolTip = nil
        switch state.phase {
        case .idle:
            statusField.stringValue = "Choose a tag and folders to begin."
        case .loading:
            statusField.stringValue = "Searching indexed items…"
        case .cancelled:
            statusField.stringValue = "Search cancelled."
        case .failed(let message):
            statusField.stringValue = "Search failed: " + message
            statusField.textColor = .systemRed
        case .finished(let result):
            switch result.completion {
            case .gatheringTimedOut:
                statusField.stringValue = "Search time limit reached. Some indexed items may not have been checked."
            case .candidateLimitReached:
                statusField.stringValue = "Search limit reached. Some indexed items were not checked."
            case .finishedGathering:
                statusField.stringValue = result.exclusions.isEmpty
                    ? "Search finished." : "Search finished with excluded items."
            }
            if result.snapshotExtent.isTruncated {
                let snapshotStatus = "Search snapshot limit reached. Some indexed items were not checked."
                statusField.stringValue = result.completion == .gatheringTimedOut
                    ? statusField.stringValue + "\n" + snapshotStatus : snapshotStatus
            }
            if result.urls.isEmpty {
                statusField.stringValue += "\nNo matches among the indexed items checked."
            }
            let partial = result.coverage == .partialIndexedCandidates ? "Partial results. " : ""
            let matches = result.urls.count == 1 ? "1 match" : "\(result.urls.count) matches"
            let checked = result.candidateMetadataReadCount == 1 ? "1 index entry" : "\(result.candidateMetadataReadCount) index entries"
            coverage.insert("\(partial)\(matches). \(checked) checked.", at: 0)
            if result.unreadSnapshotCandidateCount > 0 {
                let unchecked: String
                if result.snapshotExtent.isTruncated {
                    unchecked = result.unreadSnapshotCandidateCount == 1
                        ? "1 unique candidate within the retained snapshot was"
                        : "\(result.unreadSnapshotCandidateCount) unique candidates within the retained snapshot were"
                } else {
                    unchecked = result.unreadSnapshotCandidateCount == 1 ? "1 index entry was" : "\(result.unreadSnapshotCandidateCount) index entries were"
                }
                coverage.insert("\(unchecked) not checked.", at: 1)
            }
            if result.snapshotExtent.isTruncated {
                coverage.insert("Additional unique candidates beyond the retained snapshot: unknown.", at: 1)
            }
            let extent = result.snapshotExtent
            let tail = extent.unretainedUniqueCandidateCount.map { String($0) } ?? "unknown"
            var details = ["Matches: \(result.urls.count). Inspected candidates: \(result.candidateMetadataReadCount). Available raw index slots: \(extent.availableRawCount). Retained raw slots: \(extent.retainedCount). Duplicate URLs within retained snapshot: \(result.duplicateURLCount). Known uninspected unique candidates within retained snapshot: \(result.unreadSnapshotCandidateCount). Unique candidates in unretained snapshot tail: \(tail)."]
            let reasons: [(TagMetadataQuery.Exclusion, String)] = [
                (.missingResultURL, "missing result URL"), (.invalidResultURL, "invalid result URL"),
                (.outsideRoots, "outside selected roots"), (.ubiquitousItem, "ubiquitous item"),
                (.nonlocalVolume, "nonlocal volume"), (.symbolicLink, "symbolic link"),
                (.unavailableMetadata, "unavailable metadata"), (.metadataReadFailed, "metadata read failed")
            ]
            let exclusions = reasons.compactMap { reason, name in
                result.exclusions[reason].map { "\(name): \($0)" }
            }
            if !exclusions.isEmpty { details.append("Exclusions within retained snapshot — " + exclusions.joined(separator: "; ") + ".") }
            coverageField.toolTip = details.joined(separator: "\n")
        }
        coverageField.stringValue = coverage.joined(separator: "\n")
        table.reloadData()
        let rows = IndexSet(urls.indices.filter { state.selectedURLs.contains(urls[$0]) })
        table.selectRowIndexes(rows, byExtendingSelection: false)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        let width = max(1, scroll.contentSize.width)
        let textWidth = max(1, width - 24)
        var y: CGFloat = 12
        for field in [tagField, rootsField, statusField, coverageField] {
            field.isHidden = field.stringValue.isEmpty
            if field.isHidden { continue }
            let height = ScopedTagURLCell.height(field.stringValue, font: field.font!, width: textWidth,
                                                lineBreakMode: field.lineBreakMode)
            field.frame = NSRect(x: 12, y: y, width: textWidth, height: height)
            y += height + 8
        }
        table.tableColumns[0].width = width
        table.setFrameSize(NSSize(width: width, height: table.frame.height))
        if rowWidth != width {
            rowWidth = width
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<urls.count))
        }
        let height = urls.isEmpty ? max(44, scroll.contentSize.height - y - 12) : table.rect(ofRow: urls.count - 1).maxY
        table.frame = NSRect(x: 0, y: y, width: width, height: height)
        document.setFrameSize(NSSize(width: width, height: max(scroll.contentSize.height, y + height + 12)))
        table.needsLayout = true
        table.layoutSubtreeIfNeeded()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { urls.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        ScopedTagURLCell.height(for: urls[row], width: tableView.tableColumns[0].width)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("scoped-tag-url")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? ScopedTagURLCell ?? ScopedTagURLCell()
        cell.identifier = identifier
        cell.display(urls[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !applyingState, let request = state.request, let result = state.result else { return }
        let urls = Set(table.selectedRowIndexes.map { result.urls[$0] })
        state.select(urls, for: request.id)
        selectionChanged?(request, state.selectedURLs)
    }
}
