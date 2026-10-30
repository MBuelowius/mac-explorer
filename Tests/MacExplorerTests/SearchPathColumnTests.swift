import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func withSearchPathFixture(_ body: @MainActor (DetailsWidthFixture) async throws -> Void) async throws {
    let keys = ["column.path", DetailsSizingColumn.defaultsKey, "automaticallyFitsDetailsColumns"]
    let previous = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
    for key in keys { UserDefaults.standard.removeObject(forKey: key) }
    UserDefaults.standard.set(false, forKey: "automaticallyFitsDetailsColumns")
    defer { for (key, value) in previous { UserDefaults.standard.set(value, forKey: key) } }
    // The shared fixture isolates the journal, delegate, locations and preferences before construction,
    // retains the delegate across awaits, and cancels/drains tasks before restoring process state.
    try await withDetailsWidthFixture(body)
}

@MainActor
private func invokePathMenu(_ title: String, _ menu: NSMenu) throws {
    let item = try #require(menu.items.first { $0.title == title })
    NSApp.sendAction(try #require(item.action), to: item.target, from: item)
}

@MainActor
private final class SearchPathFitClock: DetailsAutoFitClock {
    var fire: (@MainActor () -> Void)?
    func schedule(after delay: Duration, action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        fire = action
        return { [weak self] in self?.fire = nil }
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct SearchPathColumnTests {
    @Test func fullPathsDisambiguateRecursiveBasenamesAndDispatchExistingPathSort() async throws {
        try await withSearchPathFixture { fixture in
            let root = try fixture.folder("Recursive")
            var rows: [FileEntry] = []
            for name in ["B", "A"] {
                let folder = root.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                let url = folder.appendingPathComponent("Same.txt")
                try Data([65]).write(to: url)
                rows.append(try FileEntry(url: url))
            }
            let browser = fixture.window().browser
            browser.acceptDetailsColumns(folder: root, explicit: nil, defaults: ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
            var options = BrowseOptions()
            options.recursive = true
            browser.acceptDetailsSearchContext(options)
            browser.display(rows, directory: root)
            let column = try #require(browser.table.tableColumn(withIdentifier: .init("path")))
            #expect(browser.table.tableColumns.last === column)
            #expect(column.title == "Path" && !column.isHidden)
            #expect(column.width == 200 && column.minWidth == 70 && column.maxWidth == 500)
            for row in rows.indices {
                let cell = try #require(browser.tableView(browser.table, viewFor: column, row: row) as? NSTableCellView)
                #expect(cell.textField?.stringValue == rows[row].url.path)
                #expect(cell.toolTip == rows[row].url.path)
                #expect(cell.textField?.accessibilityLabel() == rows[row].url.path)
            }
            var dispatched: [SortField] = []
            browser.sortChanged = { field, _ in dispatched.append(field) }
            browser.table.sortDescriptors = [try #require(column.sortDescriptorPrototype)]
            #expect(dispatched == [.path])
            options.sort = .path
            #expect(options.arrange(rows).map(\.url) == rows.reversed().map(\.url))
            options.ascending = false
            #expect(options.arrange(rows).map(\.url) == rows.map(\.url))
        }
    }

    @Test(arguments: [false, true], ["query", "recursive", "ordinary"])
    func firstAcceptedEmptySnapshotUsesCapturedOptionsAndLaterPartialsRetainChoices(companion: Bool, search: String) async throws {
        try await withSearchPathFixture { fixture in
            let folder = try fixture.folder("Accepted")
            let source = fixture.listing()
            var requested = BrowseOptions()
            requested.query = search == "query" ? "needle" : ""
            requested.recursive = search == "recursive"
            let saved = SavedTab(path: folder.path, options: requested, icons: false)
            let controller = fixture.window(saved: companion ? nil : saved, listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), restoring: requested, readDirectory: source.operation) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let pending = await source.next()
            #expect(!browser.acceptedSearchResults)
            if companion { controller.companion?.options = BrowseOptions(); controller.companion?.search.stringValue = "unaccepted" }
            else { controller.options = BrowseOptions(); controller.search.searchField.stringValue = "unaccepted" }
            await pending.deliver()
            #expect(browser.acceptedColumnFolder == folder)
            #expect(browser.acceptedSearchResults == (search != "ordinary"))
            let path = try #require(browser.table.tableColumn(withIdentifier: .init("path")))
            #expect(path.isHidden == (search == "ordinary"))
            browser.editDetailsColumn(.path, visible: false)
            browser.acceptDetailsWidths(["path": 310])
            await pending.deliver(finished: true)
            pending.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsColumns["path"] == false)
            #expect(browser.desiredDetailsWidths["path"] == 310)
            #expect(browser.entries.isEmpty)
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.details, .gallery, .list, .columns])
    func projectionPreservesDesiredStateAndOrdinaryPromotionSkipsBothPathDefaults(_ mode: FileBrowser.ViewMode) async throws {
        try await withSearchPathFixture { fixture in
            let folder = try fixture.folder("Menus")
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            browser.viewMode = mode
            fixture.defaults.set(false, forKey: "column.path")
            fixture.defaults.set(["path": 430], forKey: DetailsSizingColumn.defaultsKey)
            browser.editDetailsColumn(.path, visible: true)
            browser.acceptDetailsWidths(["path": 320])
            let ordinary = try #require(controller.detailsColumnMenu())
            #expect(!ordinary.items.contains { $0.title == "Path" })
            try invokePathMenu("Set Current Columns as Default", ordinary)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(settings.defaultDetailsColumns["path"] == false)
            #expect(settings.defaultDetailsColumnWidths["path"] == 430)
            var search = BrowseOptions()
            search.query = "accepted"
            browser.acceptDetailsSearchContext(search)
            browser.editDetailsColumn(.path, visible: true)
            let path = try #require(browser.table.tableColumn(withIdentifier: .init("path")))
            #expect(path.isHidden == (mode != .details))
            let menu = try #require(controller.detailsColumnMenu())
            #expect(menu.items.contains { $0.title == "Path" && $0.state == .on })
            try invokePathMenu("Set Current Columns as Default", menu)
            #expect(settings.defaultDetailsColumns["path"] == true)
            #expect(settings.defaultDetailsColumnWidths["path"] == 320)
            browser.viewMode = .details
            #expect(!path.isHidden)
            browser.acceptDetailsSearchContext(BrowseOptions())
            #expect(path.isHidden && browser.desiredDetailsColumns["path"] == true)
            browser.acceptDetailsSearchContext(search)
            #expect(!path.isHidden && browser.desiredDetailsWidths["path"] == 320)
            controller.showHome()
            #expect(path.isHidden && !browser.pathColumnAvailable)
        }
    }

    @Test(arguments: [false, true])
    func failedCancelledSupersededAndReturnedOrdinaryRequestsKeepAcceptedContext(companion: Bool) async throws {
        try await withSearchPathFixture { fixture in
            let folder = try fixture.folder("Search")
            let other = try fixture.folder("Ordinary")
            let source = fixture.listing()
            var search = BrowseOptions()
            search.query = "needle"
            let controller = fixture.window(saved: companion ? nil : SavedTab(path: folder.path, options: search, icons: false), listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), restoring: search, readDirectory: source.operation) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            browser.editDetailsColumn(.path, visible: false)
            for reason in ["failure", "cancel", "supersede"] {
                if companion { controller.companion?.navigate(other) } else { controller.navigate(other) }
                let pending = await source.next()
                let task = companion ? controller.companion?.task : controller.listingTask
                if reason == "failure" { pending.finish(CocoaError(.fileReadNoPermission)) }
                else if reason == "cancel" {
                    task?.cancel()
                    await pending.deliver(finished: true)
                    pending.finish(CancellationError())
                } else {
                    if companion { controller.companion?.navigate(folder, refresh: true) } else { controller.navigate(folder, refresh: true) }
                    let latest = await source.next()
                    await pending.deliver(finished: true)
                    pending.finish()
                    await latest.deliver(finished: true)
                    latest.finish()
                    if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
                }
                await task?.value
                #expect(browser.acceptedSearchResults)
                #expect(browser.acceptedColumnFolder == folder)
                #expect(browser.desiredDetailsColumns["path"] == false)
            }
            if companion { controller.companion?.options = BrowseOptions(); controller.companion?.navigate(folder, refresh: true) }
            else { controller.options = BrowseOptions(); controller.navigate(folder, refresh: true) }
            let returned = await source.next()
            #expect(browser.acceptedSearchResults)
            await returned.deliver(finished: true)
            returned.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(!browser.acceptedSearchResults)
            #expect(browser.desiredDetailsColumns["path"] == false)
        }
    }

    @Test(arguments: [false, true])
    func widthsFitPersistenceAndContextProjectionDoNotResetListingOrSelection(remember: Bool) async throws {
        try await withSearchPathFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Fit")
            let rows = try fixture.entries(in: folder)
            fixture.defaults.set(remember, forKey: "rememberFolderLayout")
            fixture.defaults.set(["path": 280], forKey: DetailsSizingColumn.defaultsKey)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            let source = fixture.listing()
            var search = BrowseOptions()
            search.recursive = true
            let controller = fixture.window(saved: SavedTab(path: folder.path, options: search, icons: false), listing: source)
            let initial = await source.next()
            await initial.deliver(rows, finished: true)
            initial.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            browser.select(urls: [rows[0].url])
            let selection = browser.table.selectedRowIndexes
            let options = controller.options
            let identity = controller.navigationIdentity
            let context = try #require(controller.detailsColumnContext())
            #expect(browser.desiredDetailsWidths["path"] == 280)
            try resizeDetailsColumn(browser, "path", to: 350)
            #expect(browser.desiredDetailsWidths["path"] == 350)
            #expect(settings.detailsColumnWidths(for: folder)["path"] == (remember ? 350 : nil))
            await browser.fitDetailsColumns(columns: [.path], context: context)
            let fitted = try #require(browser.desiredDetailsWidths["path"])
            #expect(fitted >= 70 && fitted <= 500)
            #expect(settings.detailsColumnWidths(for: folder)["path"] == (remember ? fitted : nil))
            browser.acceptDetailsSearchContext(BrowseOptions())
            browser.acceptDetailsSearchContext(search)
            #expect(browser.entries == rows && browser.table.selectedRowIndexes == selection)
            #expect(controller.options == options && controller.navigationIdentity == identity)
            #expect(browser.desiredDetailsWidths["path"] == fitted)
            fixture.defaults.set(["path": 420], forKey: DetailsSizingColumn.defaultsKey)
            fixture.application.applySettings(settings, changedKey: DetailsSizingColumn.defaultsKey)
            #expect(browser.desiredDetailsWidths["path"] == fitted)
            let clock = SearchPathFitClock()
            browser.detailsAutoFit = DetailsAutoFit(clock: clock)
            browser.setAutomaticallyFitsDetailsColumns(true)
            defer { browser.setAutomaticallyFitsDetailsColumns(false) }
            clock.fire?()
            await browser.automaticDetailsFitTask?.value
            #expect(browser.desiredDetailsWidths["path"] == fitted)
            #expect(browser.table.selectedRowIndexes == selection)
            #expect(DetailsSizingColumn.path.validated(900) == 500)
            #expect(DetailsSizingColumn.path.validated(1) == 70)
        }
    }

    @Test func paneContextsAndSparseFolderPreferencesRemainIndependent() async throws {
        try await withSearchPathFixture { fixture in
            let folder = try fixture.folder("Primary")
            let other = try fixture.folder("Companion")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set(["path": 270], forKey: DetailsSizingColumn.defaultsKey)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["path": 390], folder: folder)
            settings.saveDetailsColumns(["path": false], folder: folder)
            let first = fixture.listing()
            let second = fixture.listing()
            var search = BrowseOptions()
            search.query = "needle"
            let controller = fixture.window(saved: SavedTab(path: folder.path, options: search, icons: false), listing: first)
            controller.openCompanion(.folder(other), readDirectory: second.operation)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            let primary = await first.next()
            let secondary = await second.next()
            await primary.deliver(finished: true)
            await secondary.deliver(finished: true)
            primary.finish()
            secondary.finish()
            await controller.listingTask?.value
            await pane.task?.value
            #expect(controller.browser.acceptedSearchResults && !pane.browser.acceptedSearchResults)
            #expect(controller.browser.desiredDetailsColumns["path"] == false)
            #expect(controller.browser.desiredDetailsWidths["path"] == 390)
            #expect(pane.browser.desiredDetailsColumns["path"] == true)
            #expect(pane.browser.desiredDetailsWidths["path"] == 270)
            controller.secondaryIsActive = true
            let menu = try #require(controller.detailsColumnMenu())
            try invokePathMenu("Path", menu)
            #expect(controller.browser.desiredDetailsColumns["path"] == true)
            #expect(settings.detailsColumnOverride(for: folder)?["path"] == true)
            #expect(!pane.browser.pathColumnAvailable)
            #expect(settings.detailsColumnWidths(for: other).isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func staleMenuCannotWriteAfterAcceptedContextChanges(companion: Bool) async throws {
        try await withSearchPathFixture { fixture in
            let folder = try fixture.folder("Stale")
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            var search = BrowseOptions()
            search.query = "accepted"
            browser.acceptDetailsSearchContext(search)
            let menu = try #require(controller.detailsColumnMenu(for: companion ? controller.companion : nil))
            browser.acceptDetailsSearchContext(BrowseOptions())
            let before = fixture.defaults.dictionaryRepresentation() as NSDictionary
            try invokePathMenu("Path", menu)
            try invokePathMenu("Set Current Columns as Default", menu)
            #expect(before.isEqual(to: fixture.defaults.dictionaryRepresentation()))
        }
    }
}
}
