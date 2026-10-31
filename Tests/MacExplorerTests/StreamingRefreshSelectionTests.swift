import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct StreamingRefreshSelectionTests {
    private struct Panes {
        let owner: ExplorerWindow
        let companion: CompanionPane
        let source: ControlledWidthListing
        let primary: [FileEntry]
        let secondary: [FileEntry]
        let changedPrimary: FileEntry
        let changedSecondary: FileEntry
    }

    private func panes(_ fixture: DetailsWidthFixture) async throws -> Panes {
        UserDefaults.standard.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        let primary = try fixture.entries(in: fixture.root.appendingPathComponent("Primary"))
        let secondary = try fixture.entries(in: fixture.root.appendingPathComponent("Companion"))
        // Prepare both metadata versions before constructors install directory watchers.
        try Data([65, 66]).write(to: primary[0].url)
        try Data([65, 66]).write(to: secondary[0].url)
        let changedPrimary = try FileEntry(url: URL(fileURLWithPath: primary[0].url.path))
        let changedSecondary = try FileEntry(url: URL(fileURLWithPath: secondary[0].url.path))
        #expect(changedPrimary.id == primary[0].id && changedPrimary != primary[0])
        #expect(changedSecondary.id == secondary[0].id && changedSecondary != secondary[0])
        let source = fixture.listing()
        let owner = fixture.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: source.operation)
        owner.navigate(primary[0].url.deletingLastPathComponent())
        let first = await source.next()
        await first.deliver(primary, finished: true)
        first.finish()
        await owner.listingTask?.value
        owner.openCompanion(.folder(secondary[0].url.deletingLastPathComponent()), readDirectory: source.operation)
        let companion = try #require(owner.companion)
        companion.address.readFolders = { _, _ in [] }
        let second = await source.next()
        await second.deliver(secondary, finished: true)
        second.finish()
        await companion.task?.value
        await owner.gitTask?.value
        await companion.gitTask?.value
        owner.browser.select(urls: [primary[0].url])
        companion.browser.select(urls: [secondary[0].url])
        return Panes(owner: owner, companion: companion, source: source, primary: primary, secondary: secondary,
            changedPrimary: changedPrimary, changedSecondary: changedSecondary)
    }

    private func text(_ view: NSView) -> [String] {
        ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { text($0) }
    }

    @Test(arguments: [false, true], ["manual", "watcher", "tagUndoEquivalent"])
    func sameContextRefreshRetainsRowsSelectionAndPresentation(_ secondary: Bool, _ trigger: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let owner = setup.owner, pane = setup.companion
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? setup.secondary : setup.primary
            owner.secondaryIsActive = secondary
            owner.togglePreviewPane(nil)
            owner.inspector.update(owner.commandSelection)
            let inspector = text(owner.inspector.view), preview = text(owner.filePreview.view)
            var deliveries: [[FileEntry]] = []
            let original = browser.selectionChanged
            browser.selectionChanged = { selection in deliveries.append(selection); original?(selection) }
            if trigger == "watcher" {
                let folder = entries[0].url.deletingLastPathComponent()
                let callback = secondary
                    ? pane.watcherRefreshCallback(for: folder) { pane.refresh() }
                    : owner.watcherRefreshCallback(for: folder) { owner.refresh(nil) }
                await callback().value
            } else if trigger == "tagUndoEquivalent" {
                // Exercise the ordinary refresh route without installing a row-removal token.
                owner.refreshCommandPane()
            } else if secondary { pane.refresh() }
            else { owner.refresh(nil) }
            let request = await setup.source.next()
            for batch in [[entries[1]], []] {
                await request.deliver(batch)
                #expect(browser.entries == entries)
                #expect(browser.selected == [entries[0]])
                #expect(browser.table.selectedRowIndexes == IndexSet(integer: 0))
                #expect(deliveries.isEmpty)
                #expect(text(owner.inspector.view) == inspector)
                #expect(text(owner.filePreview.view) == preview)
                #expect(owner.secondaryIsActive == secondary)
            }
            await request.deliver(entries, finished: true)
            request.finish()
            await (secondary ? pane.task : owner.listingTask)?.value
            #expect(browser.entries == entries)
            #expect(browser.selected == [entries[0]])
            #expect(deliveries.isEmpty)
            #expect(text(owner.inspector.view) == inspector)
            #expect(text(owner.filePreview.view) == preview)
            #expect(owner.secondaryIsActive == secondary)
            #expect(!browser.isDeliveringListingRefresh)
        }
    }

    @Test(arguments: [false, true], ["changed", "missing", "empty"])
    func finalSnapshotReconcilesSelectionOnce(_ secondary: Bool, _ outcome: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let owner = setup.owner, pane = setup.companion
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? setup.secondary : setup.primary
            let changed = secondary ? setup.changedSecondary : setup.changedPrimary
            owner.secondaryIsActive = secondary
            owner.togglePreviewPane(nil)
            owner.inspector.update(owner.commandSelection)
            var deliveries: [[FileEntry]] = []
            var refreshDeliveries: [Bool] = []
            let original = browser.selectionChanged
            browser.selectionChanged = { [weak browser] selection in
                deliveries.append(selection)
                refreshDeliveries.append(browser?.isDeliveringListingRefresh == true)
                original?(selection)
            }
            if secondary { pane.refresh() } else { owner.refresh(nil) }
            let request = await setup.source.next()
            await request.deliver([entries[1]])
            #expect(browser.selected == [entries[0]])
            #expect(deliveries.isEmpty)
            let final = outcome == "changed" ? [changed, entries[1]] : outcome == "empty" ? [] : [entries[1]]
            await request.deliver(final, finished: true)
            request.finish()
            await (secondary ? pane.task : owner.listingTask)?.value
            #expect(browser.entries == final)
            #expect(browser.selected == (outcome == "changed" ? [changed] : []))
            #expect(owner.inspector.entries == browser.selected)
            #expect(deliveries == [outcome == "changed" ? [changed] : []])
            #expect(refreshDeliveries == [true])
            #expect(owner.secondaryIsActive == secondary)
            #expect(!browser.isDeliveringListingRefresh)
            if outcome == "changed" {
                #expect(text(owner.filePreview.view).contains { $0.contains("Size: \(ByteCountFormatter.string(fromByteCount: changed.size, countStyle: .file))") })
            } else {
                #expect(browser.table.selectedRowIndexes.isEmpty)
                #expect(text(owner.inspector.view).contains("Select an item"))
                #expect(text(owner.filePreview.view).contains("Select a file to preview"))
            }
            // A removed identity must not silently reappear on the next listing.
            if secondary { pane.refresh() } else { owner.refresh(nil) }
            let next = await setup.source.next()
            await next.deliver(entries, finished: true)
            next.finish()
            await (secondary ? pane.task : owner.listingTask)?.value
            #expect(browser.selected == (outcome == "changed" ? [entries[0]] : []))
        }
    }

    @Test(arguments: [false, true])
    func metadataDeliveryDoesNotActivatePaneButUserSelectionStillDoes(_ secondary: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let owner = setup.owner, pane = setup.companion
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? setup.secondary : setup.primary
            let changed = secondary ? setup.changedSecondary : setup.changedPrimary
            #expect(owner.window?.makeFirstResponder(browser.table) == true)
            owner.secondaryIsActive = !secondary
            owner.togglePreviewPane(nil)
            owner.inspector.update(owner.commandSelection)
            let inspector = text(owner.inspector.view), preview = text(owner.filePreview.view)
            if secondary { pane.refresh() } else { owner.refresh(nil) }
            let request = await setup.source.next()
            await request.deliver([entries[1]])
            await request.deliver([changed, entries[1]], finished: true)
            request.finish()
            await (secondary ? pane.task : owner.listingTask)?.value
            #expect(browser.selected == [changed])
            #expect(owner.secondaryIsActive == !secondary)
            #expect(text(owner.inspector.view) == inspector)
            #expect(text(owner.filePreview.view) == preview)
            #expect(!browser.isDeliveringListingRefresh)
            #expect(owner.window?.makeFirstResponder(browser.table) == true)
            browser.select(urls: [entries[1].url])
            #expect(owner.secondaryIsActive == secondary)
            #expect(browser.selected == [entries[1]])
        }
    }

    @Test(arguments: [false, true], ["query", "recursive", "kind", "date", "tag", "sort", "ascending", "hidden", "foldersFirst", "folder", "ordinaryNavigation"])
    func differentContextsContinueStreamingEveryBatch(_ secondary: Bool, _ context: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let owner = setup.owner, pane = setup.companion
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? setup.secondary : setup.primary
            var options = secondary ? pane.options : owner.options
            switch context {
            case "query": options.query = "File"
            case "recursive": options.recursive = true
            case "kind": options.kind = .documents
            case "date": options.modifiedWithinDays = 7
            case "tag": options.tag = "Cached"
            case "sort": options.sort = .size
            case "ascending": options.ascending.toggle()
            case "hidden": options.showHidden.toggle()
            case "foldersFirst": options.foldersFirst.toggle()
            default: break
            }
            if secondary { pane.options = options } else { owner.options = options }
            let folder: URL
            if context == "folder" { folder = try fixture.folder("Destination") }
            else { folder = entries[0].url.deletingLastPathComponent() }
            if secondary { pane.navigate(folder, refresh: context != "ordinaryNavigation") }
            else { owner.navigate(folder, refresh: context != "ordinaryNavigation") }
            let request = await setup.source.next()
            await request.deliver([entries[1]])
            #expect(browser.entries == [entries[1]])
            #expect(browser.selected.isEmpty)
            await request.deliver(entries)
            #expect(browser.entries == entries)
            #expect(browser.selected.isEmpty)
            await request.deliver([], finished: true)
            request.finish()
            await (secondary ? pane.task : owner.listingTask)?.value
            #expect(browser.entries.isEmpty)
            #expect(browser.selected.isEmpty)
        }
    }

    @Test(arguments: [false, true], ["failure", "cancel"])
    func interruptedPartialRefreshKeepsAcceptedRowsWithoutStickyHold(_ secondary: Bool, _ interruption: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let owner = setup.owner, pane = setup.companion
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? setup.secondary : setup.primary
            if secondary { pane.refresh() } else { owner.refresh(nil) }
            let request = await setup.source.next()
            let task = secondary ? pane.task : owner.listingTask
            await request.deliver([entries[1]])
            if interruption == "cancel" { request.finish(CancellationError()) }
            else { request.finish(POSIXError(.EACCES)) }
            await task?.value
            #expect(browser.entries == entries)
            #expect(browser.selected == [entries[0]])
            #expect(!browser.isDeliveringListingRefresh)
            if interruption == "failure" { #expect(!browser.status.stringValue.isEmpty) }
            if let window = owner.window, let sheet = window.attachedSheet {
                window.endSheet(sheet)
                sheet.orderOut(nil)
            }
            // A later changed request must present its first batch immediately.
            if secondary { pane.options.query = "File"; pane.refresh() }
            else { owner.options.query = "File"; owner.refresh(nil) }
            let next = await setup.source.next()
            await next.deliver([entries[1]])
            #expect(browser.entries == [entries[1]])
            #expect(browser.selected.isEmpty)
            await next.deliver(entries, finished: true)
            next.finish()
            await (secondary ? pane.task : owner.listingTask)?.value
        }
    }

    @Test(arguments: [(false, "navigation"), (true, "navigation"), (false, "refresh"), (true, "refresh"), (false, "closed"), (true, "closed"), (true, "replacedPane")])
    func stalePartialRefreshCannotApplyAfterInvalidation(_ secondary: Bool, _ invalidation: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let owner = setup.owner, pane = setup.companion
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? setup.secondary : setup.primary
            if secondary { pane.refresh() } else { owner.refresh(nil) }
            let stale = await setup.source.next()
            let staleTask = secondary ? pane.task : owner.listingTask
            await stale.deliver([entries[1]])
            #expect(browser.entries == entries)
            let staleGit = secondary ? pane.gitTask : owner.gitTask
            let staleAddressTasks = Array((secondary ? pane.address : owner.address).folderTasks.values)
            if invalidation == "closed" {
                owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            } else {
                if invalidation == "refresh" {
                    if secondary { pane.refresh() } else { owner.refresh(nil) }
                } else {
                    let destination = try fixture.folder("Replacement")
                    if invalidation == "replacedPane" {
                        fixture.track(pane.browser)
                        owner.openCompanion(.folder(destination), readDirectory: setup.source.operation)
                    } else if secondary { pane.navigate(destination) }
                    else { owner.navigate(destination) }
                }
                let current = await setup.source.next()
                if invalidation == "refresh" {
                    await current.deliver([entries[1]])
                    #expect(browser.entries == entries)
                    #expect(browser.selected == [entries[0]])
                }
                await current.deliver([], finished: true)
                current.finish()
                await (secondary ? owner.companion?.task : owner.listingTask)?.value
            }
            let accepted = browser.entries, selection = browser.selected
            await stale.deliver(invalidation == "closed" ? [] : entries, finished: true)
            stale.finish()
            await staleTask?.value
            await staleGit?.value
            for task in staleAddressTasks { await task.value }
            if invalidation == "replacedPane" { await pane.drainGitStatus() }
            #expect(browser.entries == accepted)
            #expect(browser.selected == selection)
            #expect(!browser.isDeliveringListingRefresh)
        }
    }

    @Test(arguments: [false, true])
    func smallerSearchSnapshotRejectsOrphanedTableRows(_ secondary: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let browser = secondary ? setup.companion.browser : setup.owner.browser
            let column = try #require(browser.table.tableColumns.first)
            for row in browser.entries.indices {
                _ = browser.table.rowView(atRow: row, makeIfNecessary: true)
            }
            if secondary { setup.companion.options.query = "File"; setup.companion.refresh() }
            else { setup.owner.options.query = "File"; setup.owner.refresh(nil) }
            let request = await setup.source.next()
            await request.deliver([], finished: true)
            request.finish()
            await (secondary ? setup.companion.task : setup.owner.listingTask)?.value
            #expect(browser.entries.isEmpty)
            #expect(browser.table.numberOfRows == 0)
            #expect(browser.tableView(browser.table, viewFor: column, row: 0) == nil)
            #expect(browser.tableView(browser.table, viewFor: column, row: 1) == nil)
            #expect(browser.tableView(browser.table, viewFor: column, row: -1) == nil)
        }
    }

    @Test func unknownDisplayContextDoesNotInferRefreshFromSearchFlag() async throws {
        try await withDetailsWidthFixture { fixture in
            let setup = try await panes(fixture)
            let browser = setup.owner.browser, entries = setup.primary
            let folder = entries[0].url.deletingLastPathComponent()
            browser.display(entries, directory: folder, listingToken: UUID())
            browser.select(urls: [entries[0].url])
            browser.acceptDetailsSearchContext(BrowseOptions())
            browser.display([entries[1]], directory: folder, listingToken: UUID(), finished: false,
                requestedOptions: BrowseOptions(), refresh: true)
            #expect(browser.entries == [entries[1]])
            #expect(browser.selected.isEmpty)
        }
    }
}
}
