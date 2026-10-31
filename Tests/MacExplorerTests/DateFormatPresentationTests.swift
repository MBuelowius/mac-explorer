import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class DateListingProbe {
    var rows: [String: [FileEntry]] = [:]
    private(set) var calls: [URL] = []
    var operation: DirectoryReadOperation {
        { [self] url, _, receive in
            let snapshot = await self.snapshot(url)
            await receive(snapshot)
        }
    }
    private func snapshot(_ url: URL) -> DirectorySnapshot {
        calls.append(url)
        return DirectorySnapshot(entries: rows[url.path] ?? [], finished: true, skipped: 0)
    }
}

@MainActor
private final class DateVisibilityWindow: NSWindow {
    var surfaceVisible = true
    override var isVisible: Bool { surfaceVisible }
    override var occlusionState: NSWindow.OcclusionState { surfaceVisible ? .visible : [] }
}

@MainActor
private final class DateFitProbeClock: DetailsAutoFitClock {
    private(set) var scheduled = 0
    private(set) var cancelled = 0
    func schedule(after delay: Duration, action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        scheduled += 1
        return { [weak self] in self?.cancelled += 1 }
    }
}

@MainActor
private struct DatePaneState: Equatable {
    let entries: [FileEntry]
    let selection: [URL]
    let selectedRows: IndexSet
    let mode: FileBrowser.ViewMode
    let grouping: FileGrouping
    let direction: FileGroupDirection
    let dateUnit: FileGroupDateUnit
    let iconSize: CGFloat
    let columns: [String]
    let widths: [CGFloat]
    let options: BrowseOptions

    init(_ browser: FileBrowser, options: BrowseOptions) {
        entries = browser.entries
        selection = browser.selected.map(\.url)
        selectedRows = browser.table.selectedRowIndexes
        mode = browser.viewMode
        grouping = browser.iconGrouping
        direction = browser.groupDirection
        dateUnit = browser.groupDateUnit
        iconSize = browser.iconSize
        columns = browser.table.tableColumns.map(\.identifier.rawValue)
        widths = browser.table.tableColumns.map(\.width)
        self.options = options
    }
}

@MainActor
private func dateControl<T: NSView>(in view: NSView, matching match: (T) -> Bool) -> T? {
    if let candidate = view as? T, match(candidate) { return candidate }
    for child in view.subviews {
        if let found: T = dateControl(in: child, matching: match) { return found }
    }
    return nil
}

extension AppKitWindowTests {
@Suite @MainActor
struct DateFormatPresentationTests {
    @Test func settingsExposeThreeChoicesSampleAndPersistOnRecreation() async throws {
        try await withDetailsWidthFixture { fixture in
            var keys: [String] = []
            @MainActor func settings() -> ExplorerSettings {
                ExplorerSettings(defaults: fixture.defaults, terminalApps: [], currentFolder: { nil }) { _, key in keys.append(key) }
            }
            let first = settings()
            defer { first.close() }
            let content = try #require(first.window?.contentView)
            let popup: NSPopUpButton = try #require(dateControl(in: content) { $0.accessibilityLabel() == "Date format" })
            let sample: NSTextField = try #require(dateControl(in: content) { $0.identifier?.rawValue == "dateFormatSample" })
            #expect(popup.itemTitles == ["Application", "System", "Universal"])
            #expect(popup.indexOfSelectedItem == 0)
            #expect(popup.focusRingType != .none)
            #expect(!sample.stringValue.isEmpty)
            #expect(fixture.defaults.object(forKey: DateTimeFormat.preferenceKey) == nil)
            let applicationSample = sample.stringValue
            for (index, format) in DateTimeFormat.allCases.enumerated() {
                popup.selectItem(at: index)
                NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
                #expect(fixture.defaults.string(forKey: DateTimeFormat.preferenceKey) == format.rawValue)
                #expect(!sample.stringValue.isEmpty)
                #expect(sample.stringValue.contains(" · "))
                if format == .universal { #expect(sample.stringValue.contains("12-31 14:30:00")) }
                if format != .application { #expect(sample.stringValue != applicationSample) }
                let reopened = settings()
                let root = try #require(reopened.window?.contentView)
                let persisted: NSPopUpButton = try #require(dateControl(in: root) { $0.accessibilityLabel() == "Date format" })
                #expect(persisted.indexOfSelectedItem == index)
                reopened.close()
            }
            #expect(keys == Array(repeating: DateTimeFormat.preferenceKey, count: 3))
        }
    }

    @Test func storedChoicePrecedesOrdinaryRestoredAndNewCompanionListings() async throws {
        try await withDetailsWidthFixture { fixture in
            let probe = DateListingProbe()
            let folder = try fixture.folder("Initial")
            fixture.defaults.set("universal", forKey: DateTimeFormat.preferenceKey)
            let ordinary = fixture.window(readDirectory: probe.operation)
            #expect(ordinary.browser.dateTimeFormat == .universal)
            ordinary.navigate(folder)
            await ordinary.listingTask?.value
            let restored = fixture.window(saved: ordinary.saved, readDirectory: probe.operation)
            #expect(restored.browser.dateTimeFormat == .universal)
            await restored.listingTask?.value
            restored.openCompanion(.folder(folder), readDirectory: probe.operation)
            let pane = try #require(restored.companion)
            #expect(pane.browser.dateTimeFormat == .universal)
            await pane.task?.value
            #expect(pane.browser.dateTimeFormat == .universal)
            #expect(probe.calls.count == 3)
            fixture.defaults.set("system", forKey: DateTimeFormat.preferenceKey)
            let restoredPair = fixture.window(saved: restored.saved, readDirectory: probe.operation)
            #expect(restoredPair.browser.dateTimeFormat == .system)
            #expect(restoredPair.companion?.browser.dateTimeFormat == .system)
            await restoredPair.listingTask?.value
            await restoredPair.companion?.task?.value
        }
    }

    @Test func changedKeyReprojectsBothPanesCachedDatesWithoutListingOrCommitReads() async throws {
        try await withDetailsWidthFixture { fixture in
            let primary = try fixture.entries(in: fixture.root.appendingPathComponent("Primary"))
            let secondary = try fixture.entries(in: fixture.root.appendingPathComponent("Secondary"))
            let probe = DateListingProbe()
            probe.rows = [primary[0].url.deletingLastPathComponent().path: primary,
                          secondary[0].url.deletingLastPathComponent().path: secondary]
            var gates: [CommitReadGate] = []
            let factory: GitCommitDetails.Factory = {
                let gate = CommitReadGate()
                gates.append(gate)
                return GitCommitDetails(reader: gate.reader, debounce: {})
            }
            defer { for gate in gates { gate.cancelAll() } }
            let controller = fixture.window(commitFactory: factory, readDirectory: probe.operation)
            controller.navigate(primary[0].url.deletingLastPathComponent())
            controller.openCompanion(.folder(secondary[0].url.deletingLastPathComponent()), readDirectory: probe.operation)
            await controller.listingTask?.value
            await controller.companion?.task?.value
            let pane = try #require(controller.companion)
            controller.showWindow(nil)
            let browsers = [controller.browser, pane.browser]
            let commit = GitItemCommit(fullSHA: String(repeating: "a", count: 40), authorName: "Fixture Author",
                authorDate: Date(timeIntervalSince1970: 1_500_000_000), subject: "Complete subject")
            for (index, browser) in browsers.enumerated() {
                browser.select(urls: [browser.entries[0].url])
                browser.iconGrouping = index == 0 ? .dateCreated : .size
                browser.groupDateUnit = index == 0 ? .month : .day
                browser.table.tableColumns[0].width = 311 + CGFloat(index)
                browser.editDetailsColumn(.gitDateDetails, visible: true)
                browser.view.window?.contentView?.layoutSubtreeIfNeeded()
                browser.view.layoutSubtreeIfNeeded()
                browser.table.layoutSubtreeIfNeeded()
                browser.updateCommitViewport()
                let call = try await gates[index].next(), task = browser.gitCommitDetails.task
                call.finish(commitHistory(call.urls, commit: commit))
                await task?.value
            }
            controller.options.sort = .created
            pane.options.sort = .modified
            pane.options.ascending = false
            let histories = (controller.history, pane.history)
            let before = [DatePaneState(controller.browser, options: controller.options), DatePaneState(pane.browser, options: pane.options)]
            let listingCount = probe.calls.count
            let readCounts = gates.map { $0.calls.count }
            var previous: [String] = []
            for format in DateTimeFormat.allCases {
                fixture.defaults.set(format.rawValue, forKey: DateTimeFormat.preferenceKey)
                fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DateTimeFormat.preferenceKey)
                let current = browsers.map { $0.detailsPresentation().text($0.entries[0], column: .modified) }
                if !previous.isEmpty { #expect(current != previous) }
                previous = current
                for (index, browser) in browsers.enumerated() {
                    let presentation = browser.detailsPresentation()
                    #expect(browser.dateTimeFormat == format)
                    for field in [DetailsSizingColumn.modified, .created] {
                        let column = try #require(browser.table.tableColumn(withIdentifier: .init(field.rawValue)))
                        let cell = try #require(browser.tableView(browser.table, viewFor: column, row: 0) as? NSTableCellView)
                        #expect(cell.textField?.stringValue == presentation.text(browser.entries[0], column: field))
                    }
                    #expect(browser.gitCommitDetails.cell(for: browser.entries[0].url, column: .gitDateDetails).text == presentation.dateFormatter.string(from: commit.authorDate))
                    #expect(browser.gitCommitDetails.cell(for: browser.entries[0].url, column: .gitMessageDetails).text == commit.subject)
                    #expect(browser.gitCommitDetails.cell(for: browser.entries[0].url, column: .gitSHADetails).tooltip == commit.fullSHA)
                    #expect(DatePaneState(browser, options: index == 0 ? controller.options : pane.options) == before[index])
                }
                #expect(controller.history == histories.0)
                #expect(pane.history == histories.1)
                #expect(probe.calls.count == listingCount)
                #expect(gates.map { $0.calls.count } == readCounts)
            }
        }
    }

    @Test func visibleClockTicksWithoutFitChurnAndSuppressesHiddenHomeAndOtherLayouts() async throws {
        try await withDetailsWidthFixture { fixture in
            let entries = try fixture.entries(in: fixture.root.appendingPathComponent("Clock"))
            var now = entries[0].modified.addingTimeInterval(5)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let gate = CommitReadGate()
            defer { gate.cancelAll() }
            let browser = FileBrowser(commitFactory: { GitCommitDetails(reader: gate.reader, debounce: {}) }, dateRenderer: renderer, dateNow: { now })
            fixture.track(browser)
            browser.home.standardLocations = { [] }
            browser.loadViewIfNeeded()
            let window = DateVisibilityWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = browser.view
            defer { browser.suspendFolderSurface(); window.contentView = nil; window.close() }
            let fitClock = DateFitProbeClock()
            browser.detailsAutoFit = DetailsAutoFit(clock: fitClock)
            var saves = 0
            browser.detailsWidthEditContext = { DetailsWidthEditContext(isCurrent: { true }, save: { _ in saves += 1 }) }
            let folder = entries[0].url.deletingLastPathComponent()
            browser.acceptDetailsColumns(folder: folder, explicit: ["created": true, "gitDateDetails": true], defaults: ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
            browser.display(entries, directory: folder)
            browser.view.layoutSubtreeIfNeeded()
            browser.table.layoutSubtreeIfNeeded()
            browser.updateCommitViewport()
            let call = try await gate.next(), task = browser.gitCommitDetails.task
            let commit = GitItemCommit(fullSHA: String(repeating: "b", count: 40), authorName: "Clock Author", authorDate: entries[0].modified, subject: "Clock subject")
            call.finish(commitHistory(call.urls, commit: commit)); await task?.value
            var ownerEvents = 0
            let priorChange = browser.gitCommitDetails.changed
            browser.gitCommitDetails.changed = { ownerEvents += 1; priorChange?() }
            browser.view.layoutSubtreeIfNeeded()
            browser.viewDidAppear()
            #expect(browser.dateClockEligible)
            #expect(browser.dateClockIsRunning)
            let modifiedIndex = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "modified" })
            let cell = try #require(browser.table.view(atColumn: modifiedIndex, row: 0, makeIfNecessary: true) as? NSTableCellView)
            #expect(cell.textField?.stringValue == "5 seconds ago")
            let frozen = browser.detailsPresentation()
            browser.acceptAutomaticDetailsFitListing()
            browser.setAutomaticallyFitsDetailsColumns(true)
            let scheduled = fitClock.scheduled, cancelled = fitClock.cancelled
            let widths = browser.table.tableColumns.map(\.width)
            for seconds in [6.0, 7, 60] {
                now = entries[0].modified.addingTimeInterval(seconds)
                browser.dateClockTick()
                #expect(cell.textField?.stringValue == renderer.snapshot(format: .application, now: now).string(from: entries[0].modified))
                #expect(browser.gitCommitDetails.cell(for: entries[0].url, column: .gitDateDetails).text == cell.textField?.stringValue)
            }
            #expect(frozen.text(entries[0], column: .modified) == "5 seconds ago")
            #expect(fitClock.scheduled == scheduled)
            #expect(fitClock.cancelled == cancelled)
            #expect(saves == 0)
            #expect(browser.table.tableColumns.map(\.width) == widths)
            #expect(gate.calls.count == 1)
            #expect(ownerEvents == 0)
            browser.setDateTimeFormat(.universal)
            #expect(!browser.dateClockIsRunning)
            #expect(fitClock.scheduled > scheduled)
            browser.setDateTimeFormat(.application)
            window.surfaceVisible = false
            let stopped = browser.detailsPresentation().dateFormatter.now
            now = now.addingTimeInterval(60)
            browser.dateClockTick()
            #expect(!browser.dateClockIsRunning)
            #expect(browser.detailsPresentation().dateFormatter.now == stopped)
            window.surfaceVisible = true
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
            #expect(browser.dateClockIsRunning)
            #expect(browser.detailsPresentation().dateFormatter.now == now)
            browser.view.isHidden = true
            browser.dateClockTick()
            #expect(!browser.dateClockIsRunning)
            browser.view.isHidden = false
            #expect(browser.dateClockIsRunning)
            browser.viewDidDisappear()
            #expect(!browser.dateClockIsRunning)
            now = now.addingTimeInterval(1)
            browser.viewDidAppear()
            #expect(browser.dateClockIsRunning)
            #expect(browser.detailsPresentation().dateFormatter.now == now)
            for mode in [FileBrowser.ViewMode.icons, .gallery, .list, .columns, .tiles] {
                browser.viewMode = mode
                #expect(!browser.dateClockEligible)
                #expect(!browser.dateClockIsRunning)
            }
            browser.viewMode = .details
            browser.displayHome(application: fixture.application)
            browser.dateClockTick()
            #expect(!browser.dateClockIsRunning)
            browser.display(entries, directory: folder)
            #expect(browser.dateClockIsRunning)
            browser.suspendFolderSurface()
            browser.dateClockTick()
            #expect(!browser.dateClockIsRunning)
            #expect(gate.calls.count == 1)
        }
    }

    @Test(arguments: [DateTimeFormat.application, .system])
    func clockDoesNotRetainBrowserAfterWindowDetaches(_ format: DateTimeFormat) async throws {
        try await withDetailsWidthFixture { fixture in
            let entries = try fixture.entries(in: fixture.root.appendingPathComponent("Disposal"))
            weak var released: FileBrowser?
            autoreleasepool {
                let browser = FileBrowser(dateNow: { entries[0].modified.addingTimeInterval(5) })
                browser.setDateTimeFormat(format)
                browser.home.standardLocations = { [] }
                browser.loadViewIfNeeded()
                let window = DateVisibilityWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = browser.view
                browser.display(entries)
                browser.viewDidAppear()
                let running = browser.dateClockIsRunning
                #expect(running == (format == .application))
                released = browser
                window.contentView = nil
                let stopped = !browser.dateClockIsRunning
                #expect(stopped)
                window.close()
            }
            // Let queued AppKit teardown finish before checking the controller lifetime.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(released == nil)
        }
    }

    @Test func bothVisiblePanesTickInTheSameWindowWithoutFocusChanges() async throws {
        try await withDetailsWidthFixture { fixture in
            let entries = try fixture.entries(in: fixture.root.appendingPathComponent("VisiblePanes"))
            var now = entries[0].modified.addingTimeInterval(5)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let browsers = [FileBrowser(dateRenderer: renderer, dateNow: { now }), FileBrowser(dateRenderer: renderer, dateNow: { now })]
            let window = DateVisibilityWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let surface = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 600))
            window.contentView = surface
            defer {
                for browser in browsers { browser.suspendFolderSurface() }
                window.contentView = nil
                window.close()
            }
            for (index, browser) in browsers.enumerated() {
                fixture.track(browser)
                browser.home.standardLocations = { [] }
                browser.loadViewIfNeeded()
                browser.view.frame = NSRect(x: CGFloat(index) * 500, y: 0, width: 500, height: 600)
                surface.addSubview(browser.view)
                browser.display(entries)
                browser.viewDidAppear()
                #expect(browser.dateClockIsRunning)
            }
            now = now.addingTimeInterval(1)
            for browser in browsers {
                browser.dateClockTick()
                #expect(browser.detailsPresentation().text(entries[0], column: .modified) == "6 seconds ago")
                #expect(browser.dateClockIsRunning)
            }
        }
    }
}
}
