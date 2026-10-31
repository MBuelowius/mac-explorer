import AppKit
import ExplorerCore

enum ActivityOutcome: Equatable {
    case running, completed, notes, failed, stopped, skipped, interrupted

    init(record: OperationRecord, isActive: Bool) {
        if isActive { self = .running }
        else if record.finished == nil { self = .interrupted }
        else if record.failed > 0 || record.items.contains(where: { $0.staging != nil }) { self = .failed }
        else if record.items.contains(where: { $0.outcome == .cancelled }) { self = .stopped }
        else if record.items.contains(where: { $0.message != nil }) { self = .notes }
        else if record.completed == 0, record.items.contains(where: { $0.outcome == .skipped }) { self = .skipped }
        else { self = .completed }
    }

    var title: String {
        switch self {
        case .running: "In progress"
        case .completed: "Completed"
        case .notes: "Completed with notes"
        case .failed: "Needs attention"
        case .stopped: "Stopped"
        case .skipped: "Skipped"
        case .interrupted: "Interrupted"
        }
    }

    var symbol: String {
        switch self {
        case .running: "arrow.triangle.2.circlepath"
        case .completed: "checkmark.circle.fill"
        case .notes, .failed, .interrupted: "exclamationmark.triangle.fill"
        case .stopped: "stop.circle"
        case .skipped: "arrow.right.circle"
        }
    }

    var color: NSColor {
        switch self {
        case .running: .controlAccentColor
        case .completed: .systemGreen
        case .notes: .systemOrange
        case .failed, .interrupted: .systemRed
        case .stopped, .skipped: .secondaryLabelColor
        }
    }

    var needsAttention: Bool {
        switch self {
        case .notes, .failed, .interrupted: true
        default: false
        }
    }
}

struct FileUndoSessionReport: Identifiable, Sendable {
    let id = UUID()
    let started = Date()
    let report: FileUndoReport

    var title: String { report.rejectionPhase == .preflight ? "Undo did not start" : "Undo stopped" }
    var summary: String {
        "\(title) · \(report.completedOriginalIndices.count) completed · \(report.failedOrUncertainOriginalIndex == nil ? 0 : 1) possibly changed · \(report.unstartedOriginalIndices.count) not attempted"
    }
    var message: String {
        let error = report.originalError?.localizedDescription ?? ""
        if report.rejectionPhase == .preflight { return "Undo did not start. \(error)" }
        return "Undo stopped after \(report.completedOriginalIndices.count) actions completed. The failed action may have changed files. Remaining actions were not attempted. Automatic Undo of this group is unavailable; details are retained for this session.\n\(error)"
    }
    func status(at index: Int) -> String {
        if report.completedOriginalIndices.contains(index) { return "Completed" }
        if report.failedOrUncertainOriginalIndex == index { return "Possibly changed" }
        return "Not attempted"
    }
    func details(at index: Int) -> String {
        let action = report.originalActions[index]
        var lines = ["\(action.title): \(status(at: index))", "Recorded location: \(action.recordedLocation.path)"]
        if let destination = action.recordedMoveDestination { lines.append("Recorded destination: \(destination.path)") }
        return lines.joined(separator: "\n")
    }
    var disclosure: String {
        ([message] + report.originalActions.indices.map { details(at: $0) }).joined(separator: "\n\n")
    }
}

@MainActor
final class ActivityPanel: NSWindowController, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private enum HistoryRow {
        case day(Date)
        case operation(OperationRecord)
        case undo(FileUndoSessionReport)
    }

    private let stop: () -> Void
    private var records: [OperationRecord] = []
    private(set) var undoReports: [FileUndoSessionReport] = []
    private var rows: [HistoryRow] = []
    private var activeID: UUID?
    private var isOperating = false
    private var isStopping = false
    private var refreshing = false
    private var elapsedTimer: Timer?
    private let history = NSTableView()
    private let items = NSTableView()
    private let detail = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "No file activity yet. Copies, moves, and items sent to Trash appear here.")
    private let summary = NSTextField(labelWithString: "Select an operation to see its items.")
    private let activeBar = NSStackView()
    private let activeLabel = NSTextField(labelWithString: "")
    private let activeFile = NSTextField(labelWithString: "")
    private let activeMetrics = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let filterID = NSToolbarItem.Identifier("ActivityFilter")
    private lazy var stopButton = NSButton(title: "Stop", target: self, action: #selector(stopOperation))
    private lazy var filter = NSSegmentedControl(labels: ["All", "Needs Attention"], trackingMode: .selectOne,
                                                target: self, action: #selector(filterChanged))

    init(stop: @escaping () -> Void) {
        self.stop = stop
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "File Activity"
        window.contentMinSize = NSSize(width: 660, height: 600)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        let toolbar = NSToolbar(identifier: "FileActivity")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        filter.selectedSegment = 0
        filter.setAccessibilityLabel("Activity filter")

        configure(history, columns: [("operation", "Operation", 340), ("status", "Status", 170), ("time", "Started", 90)])
        configure(items, columns: [("file", "Item", 300), ("status", "Status", 110), ("message", "Message", 300)])
        history.setAccessibilityLabel("File operation history")
        items.setAccessibilityLabel("Items in selected operation")
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = NSView()
        window.contentView!.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            root.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            root.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor)
        ])
        add(heading("Operation History"), to: root)
        emptyLabel.textColor = .secondaryLabelColor
        add(emptyLabel, to: root)
        let historyScroll = tableScroll(history)
        add(historyScroll, to: root)
        historyScroll.heightAnchor.constraint(equalToConstant: 170).isActive = true
        add(heading("Operation Details"), to: root)
        summary.isSelectable = true
        add(summary, to: root)
        let itemScroll = tableScroll(items)
        add(itemScroll, to: root)
        itemScroll.heightAnchor.constraint(equalToConstant: 135).isActive = true
        add(heading("Item Locations and Messages"), to: root)
        let detailsScroll = NSScrollView()
        detailsScroll.hasVerticalScroller = true
        detailsScroll.drawsBackground = false
        detail.orientation = .vertical
        detail.alignment = .leading
        detail.spacing = 10
        detail.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 12, right: 8)
        detail.translatesAutoresizingMaskIntoConstraints = false
        detailsScroll.documentView = detail
        detail.widthAnchor.constraint(equalTo: detailsScroll.contentView.widthAnchor).isActive = true
        add(detailsScroll, to: root)
        detailsScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true
        activeBar.orientation = .vertical
        activeBar.alignment = .leading
        activeBar.spacing = 5
        let activeControls = NSStackView()
        activeControls.orientation = .horizontal
        activeControls.alignment = .centerY
        activeControls.spacing = 12
        progress.style = .bar
        progress.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        activeLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        for label in [activeLabel, activeFile, activeMetrics] {
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            add(label, to: activeBar)
        }
        activeFile.isSelectable = true
        activeMetrics.textColor = .secondaryLabelColor
        activeControls.addArrangedSubview(progress)
        activeControls.addArrangedSubview(stopButton)
        add(activeControls, to: activeBar)
        stopButton.bezelStyle = .rounded
        stopButton.toolTip = "Stop the operation. Items already completed are kept."
        stopButton.setAccessibilityLabel("Stop file operation")
        add(activeBar, to: root)
        activeBar.isHidden = true
        showItem()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(records: [OperationRecord], undoReports: [FileUndoSessionReport] = [], activeID: UUID?, isOperating: Bool, isStopping: Bool) {
        let newOperation = activeID != nil && activeID != self.activeID
        self.records = records
        self.undoReports = undoReports
        self.activeID = activeID
        self.isOperating = isOperating
        self.isStopping = isStopping
        if newOperation { filter.selectedSegment = 0 }
        reloadHistory(preferredID: newOperation ? activeID : selectedHistoryID)
        let attention = records.filter { ActivityOutcome(record: $0, isActive: $0.id == activeID).needsAttention }.count + undoReports.count
        let count = "\(records.count + undoReports.count) \(records.count + undoReports.count == 1 ? "operation" : "operations")"
        window?.subtitle = attention > 0 ? "\(count) · \(attention) need attention" : count
        updateActiveOperation()
        if isOperating && elapsedTimer == nil {
            elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateActiveOperation() }
            }
        } else if !isOperating {
            elapsedTimer?.invalidate()
            elapsedTimer = nil
        }
    }

    private var selectedRecord: OperationRecord? {
        guard rows.indices.contains(history.selectedRow), case let .operation(record) = rows[history.selectedRow] else { return nil }
        return record
    }

    private var selectedUndoReport: FileUndoSessionReport? {
        guard rows.indices.contains(history.selectedRow), case let .undo(report) = rows[history.selectedRow] else { return nil }
        return report
    }

    private var selectedHistoryID: UUID? { selectedUndoReport?.id ?? selectedRecord?.id }

    private func reloadHistory(preferredID: UUID?) {
        let visible = records.filter { filter.selectedSegment == 0 || ActivityOutcome(record: $0, isActive: $0.id == activeID).needsAttention }
        let groups = Dictionary(grouping: visible, by: { Calendar.current.startOfDay(for: $0.started) })
        rows = groups.keys.sorted(by: >).flatMap { day in
            [.day(day)] + groups[day]!.sorted { $0.started > $1.started }.map { .operation($0) }
        }
        rows.insert(contentsOf: undoReports.map { .undo($0) }, at: 0)
        refreshing = true
        history.reloadData()
        let selected = rows.firstIndex { row in
            if case let .undo(report) = row { return report.id == preferredID }
            if case let .operation(record) = row { return record.id == preferredID }
            return false
        } ?? rows.firstIndex { if case .day = $0 { return false }; return true }
        history.selectRowIndexes(selected.map { IndexSet(integer: $0) } ?? IndexSet(), byExtendingSelection: false)
        refreshing = false
        emptyLabel.isHidden = !visible.isEmpty || !undoReports.isEmpty
        emptyLabel.stringValue = filter.selectedSegment == 1 ? "Nothing needs attention. There are no errors or notes to review." : "No file activity yet. Copies, moves, and items sent to Trash appear here."
        showOperation()
    }

    private func showOperation() {
        let selectedItem = items.selectedRow
        items.reloadData()
        if let retained = selectedUndoReport {
            summary.stringValue = retained.summary
            summary.toolTip = retained.summary
            let index = retained.report.originalActions.indices.contains(selectedItem) ? selectedItem : 0
            items.selectRowIndexes(retained.report.originalActions.isEmpty ? IndexSet() : IndexSet(integer: index), byExtendingSelection: false)
        } else if let record = selectedRecord {
            let outcome = ActivityOutcome(record: record, isActive: record.id == activeID)
            let finished = record.items.filter { $0.outcome != .running }.count
            let elapsed = duration(from: record.started, to: record.finished ?? Date())
            summary.stringValue = "\(record.title) · \(outcome.title) · \(record.completed) completed · \(finished) of \(record.items.count) finished · \(elapsed)"
            summary.toolTip = summary.stringValue
            let index = record.items.indices.contains(selectedItem) ? selectedItem : record.items.firstIndex(where: { $0.outcome == .running }) ?? 0
            items.selectRowIndexes(record.items.isEmpty ? IndexSet() : IndexSet(integer: index), byExtendingSelection: false)
        } else {
            summary.stringValue = "Select an operation to see its items."
        }
        showItem()
    }

    private func showItem() {
        for view in detail.arrangedSubviews { detail.removeArrangedSubview(view); view.removeFromSuperview() }
        if let retained = selectedUndoReport {
            let text = retained.report.originalActions.indices.contains(items.selectedRow)
                ? retained.message + "\n\n" + retained.details(at: items.selectedRow) : retained.message
            let label = NSTextField(wrappingLabelWithString: text)
            label.isSelectable = true
            add(label, to: detail)
            return
        }
        guard let record = selectedRecord, record.items.indices.contains(items.selectedRow) else {
            add(NSTextField(labelWithString: "Select an item to see its recorded locations and messages."), to: detail)
            return
        }
        let item = record.items[items.selectedRow]
        if let message = item.message {
            let label = NSTextField(wrappingLabelWithString: "Message: \(message)")
            label.isSelectable = true
            label.textColor = item.outcome == .failed ? .systemRed : .labelColor
            add(label, to: detail)
        }
        let paths: [(String, URL?)] = [("Source", item.source), ("Destination", item.destination),
                                       ("Partial copy", item.staging), ("Previous version", item.displaced)]
        for (title, url) in paths {
            guard let url else { continue }
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 12
            let label = NSTextField(labelWithString: title)
            label.textColor = .secondaryLabelColor
            label.widthAnchor.constraint(equalToConstant: 105).isActive = true
            let path = NSTextField(wrappingLabelWithString: url.path)
            path.isSelectable = true
            path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let reveal = ActivityRevealButton(url: url)
            row.addArrangedSubview(label)
            row.addArrangedSubview(path)
            row.addArrangedSubview(reveal)
            add(row, to: detail)
        }
    }

    private func updateActiveOperation() {
        activeBar.isHidden = !isOperating
        guard isOperating else { progress.stopAnimation(nil); return }
        stopButton.isEnabled = !isStopping
        stopButton.title = isStopping ? "Stopping…" : "Stop"
        activeFile.stringValue = ""
        activeMetrics.stringValue = ""
        if let record = records.first(where: { $0.id == activeID }) {
            let finished = record.items.filter { $0.outcome != .running }.count
            let transfer = record.transferProgress
            let phase = isStopping ? "Stopping…" : transfer?.phase.capitalized ?? "In progress"
            activeLabel.stringValue = "\(record.title) · \(phase)"
            activeLabel.setAccessibilityLabel("Active operation: \(record.title). Phase: \(phase)")
            let currentPath = transfer?.currentPath ?? record.items.first(where: { $0.outcome == .running })?.source.path
            if let currentPath, !currentPath.isEmpty {
                activeFile.stringValue = "Current file: \(currentPath)"
            }
            var metrics = ["\(finished) of \(record.items.count) items finished"]
            if let transfer {
                let completed = max(0, transfer.completedBytes)
                if let total = transfer.totalBytes, total > 0 {
                    metrics.append("\(ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                } else if completed > 0 {
                    metrics.append("\(ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)) transferred")
                }
                if !isStopping, transfer.phase == "copying", let speed = transfer.bytesPerSecond, speed.isFinite, speed > 0,
                   speed < Double(Int64.max) {
                    metrics.append("\(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file))/s")
                    if let total = transfer.totalBytes, total > completed {
                        let remaining = Double(total - completed) / speed
                        if remaining.isFinite, remaining < Double(Int.max) {
                            metrics.append("About \(duration(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: remaining))) remaining")
                        }
                    }
                }
                if let fraction = transfer.fractionCompleted, fraction.isFinite {
                    progress.isIndeterminate = false
                    progress.maxValue = 1
                    progress.doubleValue = min(1, max(0, fraction))
                } else {
                    progress.isIndeterminate = true
                }
            } else {
                progress.isIndeterminate = record.items.isEmpty
                progress.maxValue = Double(max(1, record.items.count))
                progress.doubleValue = Double(finished)
            }
            metrics.append("\(duration(from: record.started, to: Date())) elapsed")
            activeMetrics.stringValue = metrics.joined(separator: " · ")
        } else {
            activeLabel.stringValue = isStopping ? "Stopping the operation…" : "Preparing file operation…"
            activeLabel.setAccessibilityLabel(activeLabel.stringValue)
            progress.isIndeterminate = true
        }
        activeFile.isHidden = activeFile.stringValue.isEmpty
        activeMetrics.isHidden = activeMetrics.stringValue.isEmpty
        if progress.isIndeterminate { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        progress.setAccessibilityLabel([activeLabel.stringValue, activeMetrics.stringValue].joined(separator: ". "))
        for label in [activeLabel, activeFile, activeMetrics] { label.toolTip = label.stringValue }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === history ? rows.count : (selectedUndoReport?.report.originalActions.count ?? selectedRecord?.items.count ?? 0) }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if tableView === history, case .day = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if tableView === history, case .day = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let column = tableColumn?.identifier.rawValue ?? "operation"
        var text = ""
        var color = NSColor.labelColor
        if tableView === history {
            switch rows[row] {
            case let .day(day):
                text = Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday" : day.formatted(date: .long, time: .omitted)
                color = .secondaryLabelColor
            case let .undo(retained):
                switch column {
                case "status": text = retained.title; color = .systemRed
                case "time": text = retained.started.formatted(date: .omitted, time: .shortened)
                default: text = retained.summary
                }
            case let .operation(record):
                let outcome = ActivityOutcome(record: record, isActive: record.id == activeID)
                switch column {
                case "status": text = outcome.title; color = outcome.color
                case "time": text = record.started.formatted(date: .omitted, time: .shortened)
                default: text = record.items.count == 1 ? "\(record.title) · \(record.items[0].source.lastPathComponent)" : "\(record.title) · \(record.items.count) items"
                }
            }
        } else if let retained = selectedUndoReport, retained.report.originalActions.indices.contains(row) {
            switch column {
            case "status": text = retained.status(at: row)
            case "message": text = retained.message
            default:
                let action = retained.report.originalActions[row]
                text = "\(action.title) · \(action.recordedLocation.lastPathComponent)"
            }
        } else if let record = selectedRecord, record.items.indices.contains(row) {
            let item = record.items[row]
            switch column {
            case "status":
                switch item.outcome {
                case .running: text = record.id == activeID ? (row == record.items.firstIndex(where: { $0.outcome == .running }) ? "Working…" : "Waiting") : "Interrupted"
                case .completed: text = "Completed"
                case .failed: text = "Failed"; color = .systemRed
                case .cancelled: text = "Stopped"
                case .skipped: text = "Skipped"
                }
            case "message": text = item.message ?? ""
            default: text = item.source.lastPathComponent
            }
        }
        let identifier = NSUserInterfaceItemIdentifier("ActivityText")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? NSTableCellView()
        if cell.textField == nil {
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.translatesAutoresizingMaskIntoConstraints = false
            field.lineBreakMode = .byTruncatingMiddle
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                                         field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                                         field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        }
        cell.textField?.stringValue = text
        cell.textField?.textColor = color
        cell.toolTip = text
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !refreshing else { return }
        if notification.object as? NSTableView === history {
            items.deselectAll(nil)
            showOperation()
        } else { showItem() }
    }

    @objc private func filterChanged() { reloadHistory(preferredID: selectedHistoryID) }
    @objc private func stopOperation() { if isOperating && !isStopping { stop() } }

    private func configure(_ table: NSTableView, columns: [(String, String, CGFloat)]) {
        table.delegate = self
        table.dataSource = self
        table.rowHeight = 28
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.allowsEmptySelection = false
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 70
            table.addTableColumn(column)
        }
    }

    private func tableScroll(_ table: NSTableView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = table
        return scroll
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func add(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -(stack.edgeInsets.left + stack.edgeInsets.right)).isActive = true
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, filterID] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [filterID, .flexibleSpace] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == filterID else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = "Activity filter"
        item.view = filter
        return item
    }
}

@MainActor
private final class ActivityRevealButton: NSButton {
    private let url: URL

    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
        title = "Show in Finder"
        bezelStyle = .rounded
        target = self
        action = #selector(reveal)
        isEnabled = FileManager.default.fileExists(atPath: url.path)
        toolTip = isEnabled ? "Show \(url.lastPathComponent) in Finder" : "This file is no longer at its recorded location."
        setAccessibilityLabel("Show \(url.path) in Finder")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}

private func duration(from start: Date, to end: Date) -> String {
    let seconds = max(0, Int(end.timeIntervalSince(start)))
    if seconds < 1 { return "Less than a second" }
    if seconds < 60 { return "\(seconds) \(seconds == 1 ? "second" : "seconds")" }
    if seconds < 3600 { return "\(seconds / 60) min \(seconds % 60) sec" }
    return "\(seconds / 3600) hr \((seconds % 3600) / 60) min"
}
