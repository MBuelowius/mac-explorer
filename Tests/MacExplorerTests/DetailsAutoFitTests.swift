import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class DetailsFitClock: DetailsAutoFitClock {
    private struct Wait {
        let deadline: Duration
        let action: @MainActor () -> Void
    }
    private var now: Duration = .zero
    private var waits: [UUID: Wait] = [:]
    private(set) var callbacks: [@MainActor () -> Void] = []
    var pendingCount: Int { waits.count }

    func schedule(after delay: Duration, action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let id = UUID()
        waits[id] = Wait(deadline: now + delay, action: action)
        callbacks.append(action)
        return { [weak self] in self?.waits[id] = nil }
    }

    func advance(_ duration: Duration) {
        now += duration
        let ready = waits.filter { $0.value.deadline <= now }
        for (id, wait) in ready {
            waits[id] = nil
            wait.action()
        }
    }
}

@MainActor
private final class AutomaticFitFixture {
    private(set) var browsers: [FileBrowser] = []
    var listingTasks: [Task<Void, Never>] = []
    var listingRequests: [ControlledWidthListing.Request] = []

    func attach(_ browser: FileBrowser) -> DetailsFitClock {
        let clock = DetailsFitClock()
        browser.detailsAutoFit = DetailsAutoFit(clock: clock)
        browsers.append(browser)
        return clock
    }

    func cancelAndDrain() async {
        let tasks = browsers.flatMap { [$0.automaticDetailsFitTask, $0.detailsFitTask].compactMap { $0 } }
        for browser in browsers { browser.revokeAutomaticDetailsFitListing(); browser.invalidateDetailsSizing() }
        for task in tasks { task.cancel(); await task.value }
        for request in listingRequests { request.finish(CancellationError()) }
        for task in listingTasks { task.cancel(); await task.value }
        listingTasks = []
        listingRequests = []
        browsers = []
    }
}

@MainActor
private func withAutomaticFitFixture(_ body: @MainActor (DetailsWidthFixture, AutomaticFitFixture) async throws -> Void) async throws {
    let previous = UserDefaults.standard.object(forKey: "automaticallyFitsDetailsColumns")
    UserDefaults.standard.set(false, forKey: "automaticallyFitsDetailsColumns")
    defer { UserDefaults.standard.set(previous, forKey: "automaticallyFitsDetailsColumns") }
    let fixture = try DetailsWidthFixture()
    let automatic = AutomaticFitFixture()
    do { try await body(fixture, automatic) }
    catch {
        await automatic.cancelAndDrain()
        await fixture.cleanup()
        throw error
    }
    await automatic.cancelAndDrain()
    await fixture.cleanup()
}

@MainActor
private func automaticFitViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { automaticFitViews($0) }
}

extension AppKitWindowTests {
@Suite @MainActor
struct DetailsAutoFitTests {
    @Test func tagsAutomaticFitUsesChipGeometryAndRetainsHiddenWidthIntent() async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = try fixture.folder("AutomaticTags")
            let url = folder.appendingPathComponent("Tagged.txt")
            try Data([65]).write(to: url)
            try FileTags.write([FileTag("Review", color: 4), FileTag("Work", color: 6)], to: url)
            let entry = try FileEntry(url: url)
            let source = fixture.listing()
            let controller = fixture.window(listing: source,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            let browser = controller.browser
            let clock = automatic.attach(browser)
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver([entry], finished: true)
            request.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            browser.editDetailsColumn(.tags, visible: true)
            let defaultsBefore = ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumnWidths
            let presentation = browser.detailsPresentation()
            let width = presentation.width(entry, column: .tags)
            #expect(width > presentation.width(of: "Review, Work", column: .tags))
            browser.setAutomaticallyFitsDetailsColumns(true)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["tags"] == width)
            let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
            let cell = try #require(browser.table.view(atColumn: column, row: 0, makeIfNecessary: true) as? DetailsTagCell)
            #expect(cell.accessibilityValue() as? String == "Review, Work")
            browser.editDetailsColumn(.tags, visible: false)
            browser.acceptDetailsWidths(["tags": 241])
            browser.setAutomaticallyFitsDetailsColumns(false)
            browser.setAutomaticallyFitsDetailsColumns(true)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["tags"] == 241)
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumnWidths == defaultsBefore)
            #expect(!browser.detailsAutoFit.isPending)
        }
    }

    @Test func trailingDeadlineUsesLatestActionAndIndependentClocks() {
        let firstClock = DetailsFitClock()
        let secondClock = DetailsFitClock()
        let first = DetailsAutoFit(clock: firstClock)
        let second = DetailsAutoFit(clock: secondClock)
        var delivered: [Int] = []
        first.schedule { delivered.append(1) }
        firstClock.advance(.milliseconds(249))
        #expect(delivered.isEmpty)
        first.schedule { delivered.append(2) }
        second.schedule { delivered.append(3) }
        #expect(firstClock.pendingCount == 1)
        firstClock.callbacks[0]()
        firstClock.advance(.milliseconds(249))
        #expect(delivered.isEmpty)
        firstClock.advance(.milliseconds(1))
        #expect(delivered == [2])
        #expect(!first.isPending)
        #expect(second.isPending)
        secondClock.advance(.milliseconds(250))
        #expect(delivered == [2, 3])
        firstClock.callbacks.forEach { $0() }
        #expect(delivered == [2, 3])
    }

    @Test func cancellationAndDisposalReleasePayloadAndRejectLateCallbacks() {
        final class Payload {}
        let clock = DetailsFitClock()
        var scheduler: DetailsAutoFit? = DetailsAutoFit(clock: clock)
        var payload: Payload? = Payload()
        weak var weakPayload = payload
        var fired = 0
        scheduler?.schedule { [payload] in withExtendedLifetime(payload) { fired += 1 } }
        payload = nil
        #expect(weakPayload != nil)
        scheduler?.cancel()
        #expect(weakPayload == nil)
        #expect(clock.pendingCount == 0)
        clock.callbacks.forEach { $0() }
        scheduler?.schedule { fired += 1 }
        weak var weakScheduler = scheduler
        scheduler = nil
        #expect(weakScheduler == nil)
        #expect(clock.pendingCount == 0)
        clock.callbacks.forEach { $0() }
        #expect(fired == 0)
    }

    @Test func settingsDefaultOffPersistsOnlyItsKeyAcrossTwoWindowsAndBothPanes() async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let values = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(!values.automaticallyFitsDetailsColumns)
            var controllers: [ExplorerWindow] = []
            var clocks: [DetailsFitClock] = []
            var identities: [UUID] = []
            var paneIdentities: [UUID] = []
            var rowsByPane: [[FileEntry]] = []
            for index in 0..<2 {
                let a = fixture.root.appendingPathComponent("Primary\(index)")
                let b = fixture.root.appendingPathComponent("Secondary\(index)")
                let rowsA = try fixture.entries(in: a)
                let rowsB = try fixture.entries(in: b)
                let primary = fixture.listing()
                let secondary = fixture.listing()
                let controller = fixture.window(listing: primary)
                controller.navigate(a)
                controller.openCompanion(.folder(b), readDirectory: secondary.operation)
                let pane = try #require(controller.companion)
                pane.address.readFolders = { _, _ in [] }
                clocks += [automatic.attach(controller.browser), automatic.attach(pane.browser)]
                let first = await primary.next()
                let second = await secondary.next()
                await first.deliver(rowsA, finished: true)
                await second.deliver(rowsB, finished: true)
                first.finish(); second.finish()
                await controller.listingTask?.value
                await pane.task?.value
                controller.browser.select(urls: [rowsA[0].url])
                pane.browser.select(urls: [rowsB[0].url])
                controllers.append(controller)
                identities.append(controller.navigationIdentity)
                paneIdentities.append(pane.navigationIdentity)
                rowsByPane += [rowsA, rowsB]
            }
            let browsers = automatic.browsers
            #expect(browsers.allSatisfy { !$0.automaticallyFitsDetailsColumns && !$0.detailsAutoFit.isPending })
            let selections = browsers.map { $0.table.selectedRowIndexes }
            let sorts = browsers.map { $0.table.sortDescriptors }
            let widths = browsers.map(\.desiredDetailsWidths)
            let options = controllers.map(\.options)
            fixture.defaults.set("icons", forKey: "defaultViewMode")
            fixture.defaults.set("size", forKey: "defaultSortField")
            fixture.defaults.set(96, forKey: "explorerIconSize")
            fixture.defaults.set(true, forKey: "column.created")
            var keys: [String] = []
            let settings = ExplorerSettings(defaults: fixture.defaults, terminalApps: [], currentFolder: { nil }) { values, key in
                keys.append(key)
                fixture.application.applySettings(values, changedKey: key)
            }
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            tabs.selectTabViewItem(withIdentifier: "Layout")
            let toggle = try #require(automaticFitViews(content).compactMap { $0 as? NSButton }.first {
                $0.title == "Automatically fit Details columns"
            })
            #expect(toggle.state == .off)
            #expect(toggle.focusRingType != .none)
            toggle.state = .on
            let action = try #require(toggle.action)
            NSApp.sendAction(action, to: toggle.target, from: toggle)
            #expect(keys == ["automaticallyFitsDetailsColumns"])
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).automaticallyFitsDetailsColumns)
            #expect(browsers.allSatisfy { $0.automaticallyFitsDetailsColumns && $0.detailsAutoFit.isPending })
            #expect(browsers.map(\.desiredDetailsWidths) == widths)
            #expect(browsers.allSatisfy { $0.viewMode == .details && $0.iconSize == 48 && $0.iconGrouping == .none })
            #expect(browsers.allSatisfy { $0.desiredDetailsColumns["created"] == false })
            #expect(controllers.map(\.options) == options)
            for clock in clocks { clock.advance(.milliseconds(250)) }
            for browser in browsers { await browser.automaticDetailsFitTask?.value }
            #expect(browsers.map(\.entries) == rowsByPane)
            #expect(browsers.map { $0.table.selectedRowIndexes } == selections)
            #expect(browsers.map { $0.table.sortDescriptors } == sorts)
            #expect(controllers.map(\.navigationIdentity) == identities)
            #expect(controllers.compactMap { $0.companion?.navigationIdentity } == paneIdentities)
            #expect(clocks.allSatisfy { $0.pendingCount == 0 })
            #expect(browsers.allSatisfy { !$0.detailsAutoFit.isPending && $0.automaticDetailsFitTask == nil })
            #expect(controllers.map(\.options) == options)
            toggle.state = .off
            NSApp.sendAction(action, to: toggle.target, from: toggle)
            #expect(!ExplorerSettingsValues(defaults: fixture.defaults).automaticallyFitsDetailsColumns)
            #expect(browsers.allSatisfy { !$0.automaticallyFitsDetailsColumns })
        }
    }

    @Test(arguments: [false, true])
    func emptyPartialBurstsCompletionRenameAndPresentationUseLatestAcceptedRows(companion: Bool) async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = fixture.root.appendingPathComponent("Bursts")
            let rows = try fixture.entries(in: folder)
            let renamedURL = folder.appendingPathComponent("A much longer renamed filename for automatic fitting.txt")
            try Data([65]).write(to: renamedURL)
            let renamed = try FileEntry(url: renamedURL)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let clock = automatic.attach(browser)
            browser.setAutomaticallyFitsDetailsColumns(true)
            let request = await source.next()
            await request.deliver()
            #expect(!browser.detailsAutoFit.isPending)
            await request.deliver([rows[0]])
            clock.advance(.milliseconds(249))
            #expect(browser.automaticDetailsFitTask == nil)
            await request.deliver(rows)
            clock.advance(.milliseconds(249))
            #expect(browser.automaticDetailsFitTask == nil)
            await request.deliver(rows, finished: true)
            request.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            clock.advance(.milliseconds(249))
            #expect(browser.desiredDetailsWidths["name"] == 250)
            clock.advance(.milliseconds(1))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["name"] != 250)
            #expect(!browser.detailsAutoFit.isPending)

            // The controlled reader delivers the rename reload without racing a real filesystem watcher.
            if companion { controller.companion?.navigate(folder, refresh: true) }
            else { controller.navigate(folder, refresh: true) }
            let reload = await source.next()
            await reload.deliver([renamed, rows[1]], finished: true)
            reload.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            let renamedWidth = try #require(browser.desiredDetailsWidths["name"])
            let presentation = browser.detailsPresentation()
            #expect(renamedWidth >= presentation.width(of: presentation.text(renamed, column: .name), column: .name))
            UserDefaults.standard.set(24, forKey: "explorerTextSize")
            fixture.defaults.set(24, forKey: "explorerTextSize")
            fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "explorerTextSize")
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["name"]! > renamedWidth)
            #expect(!browser.detailsAutoFit.isPending)
            browser.refreshLabels(application: fixture.application)
            #expect(browser.detailsAutoFit.isPending)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            browser.view.setFrameSize(NSSize(width: 900, height: 600))
            browser.view.layoutSubtreeIfNeeded()
            #expect(!browser.detailsAutoFit.isPending)
        }
    }

    @Test(arguments: [false, true], ["off", "navigation", "close", "home", "scope", "mode", "suspend", "stop", "replace"])
    func revokedPendingOriginRejectsCancelledTimerDelivery(companion: Bool, change: String) async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = fixture.root.appendingPathComponent("Origin")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let pane = controller.companion
            let browser = try #require(companion ? pane?.browser : controller.browser)
            let clock = automatic.attach(browser)
            browser.setAutomaticallyFitsDetailsColumns(true)
            let request = await source.next()
            if let task = companion ? pane?.task : controller.listingTask { automatic.listingTasks.append(task) }
            automatic.listingRequests.append(request)
            await request.deliver(rows)
            let staleCallbacks = clock.callbacks
            let before = browser.desiredDetailsWidths
            #expect(browser.detailsAutoFit.isPending)
            switch change {
            case "off": browser.setAutomaticallyFitsDetailsColumns(false)
            case "navigation":
                let next = try fixture.folder("Pending")
                if companion { pane?.navigate(next) } else { controller.navigate(next) }
            case "close":
                if companion { pane?.closePane() }
                else { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
            case "home":
                if companion { pane?.navigate(.home) } else { controller.showHome() }
            case "scope":
                let scope = try ScopedTagLocation(tag: "Work", roots: [folder])
                if companion { pane?.navigate(.scopedTag(scope)) } else { controller.navigate(.scopedTag(scope)) }
            case "mode": browser.viewMode = .gallery
            case "suspend": browser.suspendFolderSurface()
            case "stop":
                if companion { pane?.stop() } else { _ = controller.beginListingRequest(for: folder) }
            default:
                if companion { controller.openCompanion(.folder(folder), readDirectory: fixture.listing().operation) }
                else { controller.navigate(try fixture.folder("Replacement")) }
            }
            #expect(!browser.detailsAutoFit.isPending)
            #expect(clock.pendingCount == 0)
            staleCallbacks.forEach { $0() }
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths == before)
            #expect(browser.automaticDetailsFitTask == nil)
            // Deliver through the old reader task, retaining its cancelled context.
            await request.deliver(rows, finished: true)
            request.finish()
            staleCallbacks.forEach { $0() }
            #expect(browser.desiredDetailsWidths == before)
            if change == "mode" {
                browser.viewMode = .details
                #expect(browser.detailsAutoFit.isPending)
            }
            if change == "scope" {
                fixture.track(controller.scopedTagSearch)
                if let pane { fixture.track(pane.scopedTagSearch) }
            }
        }
    }

    @Test(arguments: [false, true])
    func automaticFitKeepsItsOriginWhenOtherPaneIsActiveAndRememberOffRetainsRecord(companion: Bool) async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let a = fixture.root.appendingPathComponent("A")
            let b = fixture.root.appendingPathComponent("B")
            let rowsA = try fixture.entries(in: a)
            let rowsB = try fixture.entries(in: b)
            let primary = fixture.listing()
            let secondary = fixture.listing()
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let values = ExplorerSettingsValues(defaults: fixture.defaults)
            values.saveDetailsColumnWidths(["name": 490, "created": 380], folder: a)
            values.saveDetailsColumnWidths(["name": 590, "created": 480], folder: b)
            let controller = fixture.window(listing: primary)
            controller.navigate(a)
            controller.openCompanion(.folder(b), readDirectory: secondary.operation)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            let owner = companion ? pane.browser : controller.browser
            let other = companion ? controller.browser : pane.browser
            let clock = automatic.attach(owner)
            _ = automatic.attach(other)
            let first = await primary.next()
            let second = await secondary.next()
            await first.deliver(rowsA, finished: true)
            await second.deliver(rowsB, finished: true)
            first.finish(); second.finish()
            await controller.listingTask?.value
            await pane.task?.value
            let otherBefore = other.desiredDetailsWidths
            owner.setAutomaticallyFitsDetailsColumns(true)
            controller.secondaryIsActive = !companion
            clock.advance(.milliseconds(250))
            await owner.automaticDetailsFitTask?.value
            let folder = companion ? b : a
            #expect(other.desiredDetailsWidths == otherBefore)
            #expect(values.detailsColumnWidths(for: folder)["name"] == owner.desiredDetailsWidths["name"])
            #expect(values.detailsColumnWidths(for: folder)["created"] == (companion ? 480 : 380))
            try resizeDetailsColumn(owner, "name", to: 720)
            #expect(!owner.detailsAutoFit.isPending)
            clock.advance(.milliseconds(250))
            #expect(owner.desiredDetailsWidths["name"] == 720)
            // A later content event is allowed to overwrite a manual width and save it.
            owner.display(companion ? rowsB : rowsA, directory: folder)
            clock.advance(.milliseconds(250))
            await owner.automaticDetailsFitTask?.value
            #expect(owner.desiredDetailsWidths["name"] != 720)
            #expect(values.detailsColumnWidths(for: folder)["name"] == owner.desiredDetailsWidths["name"])
            let saved = fixture.record(folder)["detailsColumnWidths"] as? [String: Double]
            fixture.defaults.set(false, forKey: "rememberFolderLayout")
            values.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            try resizeDetailsColumn(owner, "name", to: 730)
            owner.display(companion ? rowsB : rowsA, directory: folder)
            clock.advance(.milliseconds(250))
            await owner.automaticDetailsFitTask?.value
            #expect(owner.desiredDetailsWidths["name"] != 730)
            #expect(fixture.record(folder)["detailsColumnWidths"] as? [String: Double] == saved)
            let menu = try #require(controller.detailsColumnMenu(for: companion ? pane : nil))
            let item = try #require(menu.items.first { $0.title == "Set Current Columns as Default" })
            let action = try #require(item.action)
            NSApp.sendAction(action, to: item.target, from: item)
            #expect(fixture.record(folder)["detailsColumnWidths"] as? [String: Double] == saved)
        }
    }

    @Test func headerGestureAndExplicitManualFitCancelAutomaticButOffDoesNotCancelManual() async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = fixture.root.appendingPathComponent("Manual")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let browser = controller.browser
            let clock = automatic.attach(browser)
            let request = await source.next()
            await request.deliver(Array(repeating: rows[0], count: 300), finished: true)
            request.finish()
            await controller.listingTask?.value
            browser.setAutomaticallyFitsDetailsColumns(true)
            try resizeDetailsColumn(browser, "name", to: 610)
            #expect(!browser.detailsAutoFit.isPending)
            clock.callbacks.forEach { $0() }
            #expect(browser.desiredDetailsWidths["name"] == 610)
            browser.scheduleAutomaticDetailsFit()
            clock.advance(.milliseconds(250))
            let automaticTask = browser.automaticDetailsFitTask
            #expect(automaticTask != nil)
            browser.beginDetailsHeaderTracking()
            browser.endDetailsHeaderTracking()
            await automaticTask?.value
            #expect(browser.desiredDetailsWidths["name"] == 610)
            browser.scheduleAutomaticDetailsFit()
            let context = try #require(controller.detailsColumnContext())
            var yielded = false
            await browser.fitDetailsColumns(columns: [.name], context: context, yield: {
                yielded = true
                browser.setAutomaticallyFitsDetailsColumns(false)
            })
            #expect(yielded)
            #expect(browser.desiredDetailsWidths["name"] != 610)
            #expect(!browser.detailsAutoFit.isPending)
            try resizeDetailsColumn(browser, "name", to: 620)
            let menu = try #require(controller.detailsColumnMenu())
            let item = try #require(menu.items.first { $0.title == "All Columns to Fit" })
            let action = try #require(item.action)
            NSApp.sendAction(action, to: item.target, from: item)
            let manual = browser.detailsFitTask
            browser.setAutomaticallyFitsDetailsColumns(true)
            browser.setAutomaticallyFitsDetailsColumns(false)
            await manual?.value
            #expect(browser.desiredDetailsWidths["name"] != 620)
            try resizeDetailsColumn(browser, "name", to: 630)
            browser.beginDetailsHeaderTracking()
            let index = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "name" })
            _ = browser.tableView(browser.table, sizeToFitWidthOfColumn: index)
            browser.endDetailsHeaderTracking()
            await browser.detailsFitTask?.value
            #expect(browser.desiredDetailsWidths["name"] != 630)
        }
    }

    @Test(arguments: ["off", "navigation", "close", "mode", "manual"], [false, true])
    func revokedAutomaticTaskCannotCommitItsCapturedSnapshot(change: String, atBatchBoundary: Bool) async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = fixture.root.appendingPathComponent("Queued")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let browser = controller.browser
            let clock = automatic.attach(browser)
            let request = await source.next()
            await request.deliver(Array(repeating: rows[0], count: 300), finished: true)
            request.finish()
            await controller.listingTask?.value
            browser.setAutomaticallyFitsDetailsColumns(true)
            @MainActor func revoke() throws {
                switch change {
                case "off": browser.setAutomaticallyFitsDetailsColumns(false)
                case "navigation": controller.navigate(try fixture.folder("Pending"))
                case "close": controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                case "mode": browser.viewMode = .icons
                default: try resizeDetailsColumn(browser, "name", to: 740)
                }
            }
            var yielded = false
            browser.scheduleAutomaticDetailsFit(yield: {
                yielded = true
                do { try revoke() }
                catch { Issue.record(error) }
            })
            clock.advance(.milliseconds(250))
            let task = try #require(browser.automaticDetailsFitTask)
            let before = browser.desiredDetailsWidths
            if !atBatchBoundary { try revoke() }
            await task.value
            #expect(yielded == atBatchBoundary)
            var expected = before
            if change == "manual" { expected["name"] = 740 }
            #expect(browser.desiredDetailsWidths == expected)
            #expect(browser.automaticDetailsFitTask == nil)
            #expect(!browser.detailsAutoFit.isPending)
        }
    }

    @Test(arguments: [false, true])
    func failureCancellationAndSupersessionPreserveAcceptedWidthsThenRecover(companion: Bool) async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let a = fixture.root.appendingPathComponent("Accepted")
            let rows = try fixture.entries(in: a)
            let b = try fixture.folder("Rejected")
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(a), readDirectory: source.operation) }
            else { controller.navigate(a) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let pane = controller.companion
            let browser = try #require(companion ? pane?.browser : controller.browser)
            let clock = automatic.attach(browser)
            browser.setAutomaticallyFitsDetailsColumns(true)
            let initial = await source.next()
            await initial.deliver(rows, finished: true)
            initial.finish()
            if companion { await pane?.task?.value } else { await controller.listingTask?.value }
            try resizeDetailsColumn(browser, "name", to: 680)
            if companion { pane?.navigate(b) } else { controller.navigate(b) }
            let failed = await source.next()
            let failureTask = companion ? pane?.task : controller.listingTask
            failed.finish(CocoaError(.fileReadNoPermission))
            await failureTask?.value
            #expect(browser.acceptedColumnFolder == a)
            #expect(browser.desiredDetailsWidths["name"] == 680)
            #expect(!browser.detailsAutoFit.isPending)
            if companion { pane?.navigate(b) } else { controller.navigate(b) }
            let cancelled = await source.next()
            let cancelledTask = companion ? pane?.task : controller.listingTask
            cancelledTask?.cancel()
            await cancelled.deliver(rows, finished: true)
            cancelled.finish(CancellationError())
            await cancelledTask?.value
            #expect(browser.acceptedColumnFolder == a)
            #expect(browser.desiredDetailsWidths["name"] == 680)
            if companion { pane?.navigate(b) } else { controller.navigate(b) }
            let obsolete = await source.next()
            let obsoleteTask = companion ? pane?.task : controller.listingTask
            automatic.listingRequests.append(obsolete)
            if let obsoleteTask { automatic.listingTasks.append(obsoleteTask) }
            if companion { pane?.navigate(a, refresh: true) } else { controller.navigate(a, refresh: true) }
            let recovery = await source.next()
            await obsolete.deliver(rows, finished: true)
            #expect(browser.desiredDetailsWidths["name"] == 680)
            await recovery.deliver(rows, finished: true)
            recovery.finish()
            if companion { await pane?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.detailsAutoFit.isPending)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["name"] != 680)
            #expect(browser.acceptedColumnFolder == a)
        }
    }

    @Test func measurementUsesDeliveredTextAfterFilesDisappearAndDoesNotReloadOrSelect() async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = fixture.root.appendingPathComponent("Cached")
            let rows = try fixture.entries(in: folder)
            let browser = FileBrowser()
            browser.home.standardLocations = { [] }
            browser.loadViewIfNeeded()
            let clock = automatic.attach(browser)
            var saves: [[String: CGFloat]] = []
            browser.detailsWidthEditContext = { DetailsWidthEditContext(isCurrent: { true }, save: { saves.append($0) }) }
            browser.acceptDetailsColumns(folder: folder, explicit: nil, defaults: ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
            browser.acceptAutomaticDetailsFitListing()
            browser.display(rows, directory: folder)
            browser.select(urls: [rows[1].url])
            let selection = browser.table.selectedRowIndexes
            let sorts = browser.table.sortDescriptors
            var selectionCallbacks = 0
            browser.selectionChanged = { _ in selectionCallbacks += 1 }
            for row in rows { try FileManager.default.removeItem(at: row.url) }
            browser.setAutomaticallyFitsDetailsColumns(true)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(saves.count == 1)
            #expect(browser.entries == rows)
            #expect(browser.table.selectedRowIndexes == selection)
            #expect(browser.table.sortDescriptors == sorts)
            #expect(selectionCallbacks == 0)
            #expect(!browser.detailsAutoFit.isPending)
            browser.suspendFolderSurface()
        }
    }

    @Test(arguments: [false, true])
    func pendingBrowserIsNotRetainedByClockOrCapturedOwner(automaticEnabled: Bool) async throws {
        try await withAutomaticFitFixture { fixture, _ in
            let folder = fixture.root.appendingPathComponent("Released")
            let rows = try fixture.entries(in: folder)
            let clock = DetailsFitClock()
            var saves = 0
            weak var released: FileBrowser?
            // AppKit's autoreleased view setup must drain before checking controller ownership.
            autoreleasepool {
                let browser = FileBrowser()
                released = browser
                browser.home.standardLocations = { [] }
                browser.loadViewIfNeeded()
                browser.detailsAutoFit = DetailsAutoFit(clock: clock)
                browser.detailsWidthEditContext = { DetailsWidthEditContext(isCurrent: { true }, save: { _ in saves += 1 }) }
                browser.acceptDetailsColumns(folder: folder, explicit: nil, defaults: ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
                browser.acceptAutomaticDetailsFitListing()
                browser.display(rows, directory: folder)
                browser.setAutomaticallyFitsDetailsColumns(automaticEnabled)
                #expect(clock.pendingCount == (automaticEnabled ? 1 : 0))
            }
            #expect(released == nil)
            #expect(clock.pendingCount == 0)
            clock.callbacks.forEach { $0() }
            #expect(saves == 0)
        }
    }

    @Test func savedRefreshAndGitDeliveryScheduleWithoutReadingAgainOrSelfRescheduling() async throws {
        try await withAutomaticFitFixture { fixture, automatic in
            let folder = fixture.root.appendingPathComponent("Saved")
            let rows = try fixture.entries(in: folder)
            fixture.defaults.set(true, forKey: "automaticallyFitsDetailsColumns")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let values = ExplorerSettingsValues(defaults: fixture.defaults)
            values.saveDetailsColumnWidths(["name": 450], folder: folder)
            let source = fixture.listing()
            let controller = fixture.window(saved: SavedTab(path: folder.path, options: BrowseOptions(), icons: false), listing: source)
            let browser = controller.browser
            let clock = automatic.attach(browser)
            let request = await source.next()
            #expect(!browser.detailsAutoFit.isPending)
            await request.deliver(rows, finished: true)
            request.finish()
            await controller.listingTask?.value
            #expect(browser.desiredDetailsWidths["name"] == 450)
            #expect(browser.detailsAutoFit.isPending)
            await controller.gitTask?.value
            let change = GitChange(index: "A", worktree: " ")
            let git = GitSnapshot(root: folder, metadata: folder.appendingPathComponent(".git"),
                branch: "main", author: nil, message: nil, committed: nil, changes: [rows[0].url.path: change])
            browser.updateGit(git)
            #expect(browser.detailsAutoFit.isPending)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["name"] != 450)
            #expect(!browser.detailsAutoFit.isPending)
            browser.updateGit(git)
            #expect(!browser.detailsAutoFit.isPending)
            browser.editDetailsColumn(.git, visible: true)
            #expect(browser.detailsAutoFit.isPending)
            let cached = browser.detailsPresentation()
            #expect(cached.text(rows[0], column: .git).isEmpty)
            #expect(cached.gitStatuses[rows[0].url.path]?.title == change.title)
            #expect(cached.width(rows[0], column: .git) == 32)
            clock.advance(.milliseconds(250))
            await browser.automaticDetailsFitTask?.value
            #expect(!browser.detailsAutoFit.isPending)
            #expect(clock.pendingCount == 0)
            clock.advance(.seconds(5))
            #expect(browser.automaticDetailsFitTask == nil)
        }
    }
}
}
