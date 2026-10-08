import AppKit
import SwiftUI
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

    var color: Color {
        switch self {
        case .running: .accentColor
        case .completed: Color(nsColor: .systemGreen)
        case .notes: Color(nsColor: .systemOrange)
        case .failed, .interrupted: Color(nsColor: .systemRed)
        case .stopped, .skipped: .secondary
        }
    }

    var needsAttention: Bool {
        switch self {
        case .notes, .failed, .interrupted: true
        default: false
        }
    }
}

@MainActor
final class ActivityState: ObservableObject {
    @Published var records: [OperationRecord] = []
    @Published var activeID: UUID?
    @Published var isOperating = false
    @Published var isStopping = false
    @Published var attentionOnly = false
    let stop: () -> Void

    init(stop: @escaping () -> Void) { self.stop = stop }
}

@MainActor
final class ActivityPanel: NSWindowController, NSToolbarDelegate {
    private let state: ActivityState
    private let filterID = NSToolbarItem.Identifier("ActivityFilter")
    private lazy var filter = NSSegmentedControl(labels: ["All", "Needs Attention"], trackingMode: .selectOne,
                                                  target: self, action: #selector(filterChanged(_:)))

    init(stop: @escaping () -> Void) {
        state = ActivityState(stop: stop)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 460),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "File Activity"
        window.contentMinSize = NSSize(width: 540, height: 320)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.contentViewController = NSHostingController(rootView: ActivityView(state: state))
        let toolbar = NSToolbar(identifier: "FileActivity")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        filter.selectedSegment = 0
        filter.setAccessibilityLabel("Activity filter")
        window.setContentSize(NSSize(width: 700, height: 460))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(records: [OperationRecord], activeID: UUID?, isOperating: Bool, isStopping: Bool) {
        if let activeID, activeID != state.activeID {
            state.attentionOnly = false
            filter.selectedSegment = 0
        }
        state.activeID = activeID
        state.isOperating = isOperating
        state.isStopping = isStopping
        state.records = records
        let attention = records.filter { ActivityOutcome(record: $0, isActive: $0.id == activeID).needsAttention }.count
        let count = "\(records.count) \(records.count == 1 ? "operation" : "operations")"
        window?.subtitle = attention > 0 ? "\(count) · \(attention) \(attention == 1 ? "needs" : "need") attention" : count
    }

    @objc private func filterChanged(_ sender: NSSegmentedControl) { state.attentionOnly = sender.selectedSegment == 1 }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, filterID] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [filterID, .flexibleSpace] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = "Activity filter"
        item.view = filter
        return item
    }
}

private struct ActivityView: View {
    @ObservedObject var state: ActivityState

    private var visibleRecords: [OperationRecord] {
        state.attentionOnly ? state.records.filter { ActivityOutcome(record: $0, isActive: $0.id == state.activeID).needsAttention } : state.records
    }
    private var groups: [(day: Date, records: [OperationRecord])] {
        Dictionary(grouping: visibleRecords, by: { Calendar.current.startOfDay(for: $0.started) })
            .map { (day: $0.key, records: $0.value) }.sorted { $0.day > $1.day }
    }

    var body: some View {
        VStack(spacing: 0) {
            if visibleRecords.isEmpty {
                emptyState
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 0).id("ActivityTop")
                            ForEach(groups, id: \.day) { group in
                                Text(dayTitle(group.day)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 4)
                                ForEach(group.records) { record in
                                    ActivityEntry(record: record, isActive: record.id == state.activeID).id(record.id)
                                    Divider().padding(.leading, 80).padding(.trailing, 24)
                                }
                            }
                        }
                        .padding(.bottom, 20)
                    }
                    .accessibilityLabel("File operation history")
                    .onChange(of: visibleRecords.map(\.id), initial: true) { _, _ in scroll.scrollTo("ActivityTop", anchor: .top) }
                }
            }
            if state.isOperating { activeOperation }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: state.attentionOnly ? "checkmark.circle" : "tray")
                .font(.system(size: 32, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(state.attentionOnly ? "Nothing needs attention" : "No file activity yet").font(.headline)
            Text(state.attentionOnly ? "There are no errors or notes to review." : "Copies, moves, and items sent to Trash appear here.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 290)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
    }

    private var activeOperation: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 20) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 8) {
                    if let record = state.records.first(where: { $0.id == state.activeID }) {
                        let finished = record.items.filter { $0.outcome != .running }.count
                        Text(state.isStopping ? "Stopping the operation…" : "\(record.title) · \(finished) of \(record.items.count) items finished").font(.callout)
                    } else {
                        Text(state.isStopping ? "Stopping the operation…" : "Preparing file operation…").font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(state.isStopping ? "Stopping…" : "Stop", action: state.stop)
                    .disabled(state.isStopping).controlSize(.regular)
                    .help("Stop the operation. Items already completed are kept.").accessibilityLabel("Stop file operation")
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct ActivityEntry: View {
    let record: OperationRecord
    let isActive: Bool
    @State private var expanded = false

    private var outcome: ActivityOutcome { ActivityOutcome(record: record, isActive: isActive) }
    private var singleItem: OperationItem? { record.items.count == 1 ? record.items.first : nil }
    private var title: String { singleItem?.source.lastPathComponent ?? "\(record.title) · \(record.items.count) items" }
    private var route: String {
        let sources = Set(record.items.map { $0.source.deletingLastPathComponent() })
        let destinations = Set(record.items.compactMap { $0.destination?.deletingLastPathComponent() })
        let from = sources.count == 1 ? folderName(sources.first!) : "\(sources.count) folders"
        let to = record.title == "Move to Trash" ? "Trash" : destinations.count == 1 ? folderName(destinations.first!) : "\(destinations.count) folders"
        return "\(record.title) · \(from) → \(to)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                icon
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Text(route).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(route)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 6) {
                    Label(outcome.title, systemImage: outcome.symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(outcome.color)
                    Text(record.started.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 12) {
                ActivityOperationProgress(record: record, isActive: isActive)
                HStack(spacing: 12) {
                    if isActive {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("\(duration(from: record.started, to: context.date)) elapsed")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(metadata).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    if let singleItem { ActivityReveal(item: singleItem) }
                    Button {
                        expanded.toggle()
                    } label: {
                        Label(expanded ? "Hide Details" : "Details", systemImage: expanded ? "chevron.up" : "chevron.down")
                    }
                    .buttonStyle(.borderless).font(.caption).fixedSize()
                    .accessibilityLabel("\(expanded ? "Hide" : "Show") details for \(title)")
                }
                if let message = singleItem?.message { ActivityMessage(message: message) }
                if expanded { details }
            }
            .padding(.leading, 56)
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .onAppear { if isActive || outcome.needsAttention { expanded = true } }
        .onChange(of: outcome.needsAttention) { _, needsAttention in if needsAttention { expanded = true } }
    }

    private var metadata: String {
        var parts = [itemSummary(record)]
        if let finished = record.finished { parts.append(duration(from: record.started, to: finished)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var icon: some View {
        if let item = singleItem {
            Image(nsImage: NSWorkspace.shared.icon(forFile: (item.destination ?? item.source).path))
                .resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
        } else {
            Image(systemName: record.title == "Move to Trash" ? "trash" : "folder")
                .font(.system(size: 30, weight: .light)).foregroundStyle(.secondary).frame(width: 40, height: 40).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var details: some View {
        if let singleItem {
            ActivityPaths(item: singleItem)
        } else {
            let currentIndex = record.items.firstIndex(where: { $0.outcome == .running })
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(Array(record.items.enumerated()), id: \.offset) { index, item in
                    ActivityFileRow(item: item, isCurrent: isActive && index == currentIndex)
                }
            }
        }
    }
}

private struct ActivityOperationProgress: View {
    let record: OperationRecord
    let isActive: Bool

    private var finished: Int { isActive ? record.items.filter { $0.outcome != .running }.count : record.completed }
    private var indeterminate: Bool { isActive && record.items.count == 1 && finished == 0 }
    private var label: String { "\(finished) of \(record.items.count) \(isActive ? "items finished" : "completed")" }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(label)
                Spacer()
                if !indeterminate {
                    Text("\(finished * 100 / max(1, record.items.count))%")
                        .monospacedDigit()
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if indeterminate {
                ProgressView().progressViewStyle(.linear)
                    .accessibilityLabel("Processing \(record.items[0].source.lastPathComponent)")
            } else {
                ProgressView(value: Double(finished), total: Double(max(1, record.items.count)))
                    .tint(isActive ? Color.accentColor : Color(nsColor: .systemGreen))
                    .accessibilityLabel(label)
            }
        }
    }
}

private struct ActivityFileRow: View {
    let item: OperationItem
    let isCurrent: Bool
    @State private var expanded = false

    private var status: String {
        switch item.outcome {
        case .running: isCurrent ? "Working…" : "Waiting"
        case .completed: "Completed"
        case .failed: "Failed"
        case .cancelled: "Stopped"
        case .skipped: "Skipped"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: (item.destination ?? item.source).path))
                    .resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
                Text(item.source.lastPathComponent).font(.callout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                Spacer(minLength: 8)
                Text(status).font(.caption).foregroundStyle(item.outcome == .failed ? Color(nsColor: .systemRed) : .secondary)
                ActivityReveal(item: item)
            }
            if isCurrent && item.outcome == .running {
                ProgressView().progressViewStyle(.linear)
                    .accessibilityLabel("Processing \(item.source.lastPathComponent)")
            }
            if let message = item.message { ActivityMessage(message: message) }
            DisclosureGroup("Locations", isExpanded: $expanded) { ActivityPaths(item: item).padding(.top, 8) }
                .font(.caption).tint(.secondary)
        }
        .onAppear { if item.staging != nil { expanded = true } }
    }
}

private struct ActivityPaths: View {
    let item: OperationItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            path("Source", url: item.source)
            if let destination = item.destination { path("Destination", url: destination) }
            if let staging = item.staging { path("Partial copy", url: staging) }
            if let displaced = item.displaced { path("Previous version", url: displaced) }
        }
        .font(.caption)
    }

    private func path(_ label: String, url: URL) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 88, alignment: .leading)
            Text(displayPath(url)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ActivityReveal: View {
    let item: OperationItem

    var body: some View {
        let candidates = item.outcome == .completed ? [item.destination, item.source] : [item.source]
        let url = candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
        Button {
            if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 12))
        }
        .buttonStyle(.borderless).disabled(url == nil)
        .help(url.map { "Show \($0.lastPathComponent) in Finder" } ?? "This file is no longer at its recorded location.")
        .accessibilityLabel("Show \(item.source.lastPathComponent) in Finder")
    }
}

private struct ActivityMessage: View {
    let message: String

    var body: some View {
        Label {
            Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
        }
        .font(.callout).foregroundStyle(.secondary)
    }
}

private func dayTitle(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) { return "Today" }
    if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
    return date.formatted(date: .long, time: .omitted)
}

private func folderName(_ url: URL) -> String {
    url.path == FileManager.default.homeDirectoryForCurrentUser.path ? "Home" : FileManager.default.displayName(atPath: url.path)
}

private func displayPath(_ url: URL) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    if url.path == home { return "~" }
    if url.path.hasPrefix(home + "/") { return "~" + url.path.dropFirst(home.count) }
    return url.path
}

private func duration(from start: Date, to end: Date) -> String {
    let seconds = max(0, Int(end.timeIntervalSince(start)))
    if seconds < 1 { return "Less than a second" }
    if seconds < 60 { return "\(seconds) \(seconds == 1 ? "second" : "seconds")" }
    if seconds < 3600 { return "\(seconds / 60) min \(seconds % 60) sec" }
    return "\(seconds / 3600) hr \((seconds % 3600) / 60) min"
}

private func itemSummary(_ record: OperationRecord) -> String {
    let counts: [(ItemOutcome, String)] = [(.failed, "failed"), (.skipped, "skipped"), (.cancelled, "stopped")]
    return counts.compactMap { outcome, label in
        let count = record.items.filter { $0.outcome == outcome }.count
        return count > 0 ? "\(count) \(label)" : nil
    }.joined(separator: " · ")
}
