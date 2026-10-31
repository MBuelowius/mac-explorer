import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func invokeStatusMenu(_ menu: NSMenu, _ title: String) throws {
    let item = try #require(menu.items.first { $0.title == title })
    let action = try #require(item.action)
    NSApp.sendAction(action, to: item.target, from: item)
}

@MainActor
private func statusSnapshot(root: URL, entry: FileEntry) -> GitSnapshot {
    GitSnapshot(root: root, metadata: root.appendingPathComponent(".git"), branch: "fixture",
        author: nil, message: nil, committed: nil,
        changes: [entry.url.path: GitChange(index: "?", worktree: "?")])
}

@MainActor
private final class StatusDeliveryGate {
    private var delivery: CheckedContinuation<GitSnapshot?, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    func read() async -> GitSnapshot? {
        await withCheckedContinuation { continuation in
            delivery = continuation
            entered?.resume()
            entered = nil
        }
    }

    func waitUntilEntered() async {
        if delivery != nil { return }
        await withCheckedContinuation { entered = $0 }
    }

    func finish(_ snapshot: GitSnapshot?) {
        delivery?.resume(returning: snapshot)
        delivery = nil
    }
}

private actor StatusReadProbe {
    private(set) var calls = 0
    func read() -> GitSnapshot? { calls += 1; return nil }
}

extension AppKitWindowTests {
@Suite @MainActor
struct GitStatusColumnTests {
    @Test func defaultsPreserveExplicitFalseMalformedFallbackAndOpaqueFolderData() async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let values = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(values.defaultDetailsColumns["git"] == true)
            #expect(values.defaultDetailsColumns["created"] == false)
            let folder = try fixture.folder("Preferences")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let record: [String: Any] = ["detailsColumnVisibility": ["git": false, "future": "opaque"],
                "detailsColumnWidths": ["git": 321, "future": "opaque"], "future": ["retain": true]]
            fixture.defaults.set([folder.path: record], forKey: "folderLayouts")
            let controller = fixture.window(commitFactory: {
                GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
            })
            let browser = controller.browser
            let malformed: [(Any, Bool)] = [(false, false), ("false", true), (0, true)]
            for (raw, expected) in malformed {
                fixture.defaults.set(raw, forKey: "column.git")
                let before = fixture.defaults.dictionaryRepresentation() as NSDictionary
                #expect(values.defaultDetailsColumns["git"] == expected)
                #expect(values.detailsColumnOverride(for: folder)?["git"] == false)
                browser.acceptDetailsColumns(folder: folder, explicit: nil, defaults: values.defaultDetailsColumns)
                #expect(browser.desiredDetailsColumns["git"] == expected)
                browser.acceptDetailsColumns(folder: folder, explicit: values.detailsColumnOverride(for: folder),
                    defaults: values.defaultDetailsColumns)
                #expect(browser.desiredDetailsColumns["git"] == false)
                #expect(before.isEqual(to: fixture.defaults.dictionaryRepresentation()))
            }
            #expect((record as NSDictionary).isEqual(to: fixture.record(folder)))
        }
    }

    @Test(arguments: [false, true])
    func currentSnapshotShowsCellsAndSearchSuppressesStaleCallbacksWithoutReads(companion: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Repository")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            let statusReads = StatusReadProbe()
            controller.gitReader = { _ in await statusReads.read() }
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let request = await source.next()
            await request.deliver(rows, finished: true)
            request.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            await (companion ? controller.companion?.gitTask : controller.gitTask)?.value
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let initialReads = await statusReads.calls
            browser.updateGit(statusSnapshot(root: fixture.root, entry: rows[0]))
            #expect(browser.gitStatusColumnAvailable)
            let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "git" })
            #expect(!browser.table.tableColumns[column].isHidden)
            #expect(browser.table.tableColumns[column].sortDescriptorPrototype == nil)
            let cell = try #require(browser.table.view(atColumn: column, row: 0, makeIfNecessary: true) as? FileCell)
            #expect(cell.textField?.stringValue == "")
            #expect(cell.imageView?.image != nil)
            #expect(cell.toolTip == "Untracked")
            #expect(cell.accessibilityLabel() == "Untracked")
            #expect(cell.accessibilityValue() as? String == "Untracked")
            #expect(browser.detailsPresentation().gitStatuses[rows[0].url.path]?.title == "Untracked")
            let menu = try #require(controller.detailsColumnMenu(for: companion ? controller.companion : nil))
            for recursive in [false, true] {
                var options = BrowseOptions()
                options.query = recursive ? "" : "File"
                options.recursive = recursive
                browser.acceptDetailsSearchContext(options)
                #expect(!browser.gitStatusColumnAvailable)
                #expect(browser.table.tableColumns[column].isHidden)
                #expect(controller.detailsColumnMenu(for: companion ? controller.companion : nil)?.items.contains { $0.title == "Git Status" } == false)
                let before = fixture.defaults.dictionaryRepresentation() as NSDictionary
                let desired = browser.desiredDetailsColumns
                try invokeStatusMenu(menu, "Git Status")
                #expect(browser.desiredDetailsColumns == desired)
                try invokeStatusMenu(menu, "Set Current Columns as Default")
                let searchMenu = try #require(controller.detailsColumnMenu(for: companion ? controller.companion : nil))
                try invokeStatusMenu(searchMenu, "Set Current Columns as Default")
                #expect(fixture.defaults.object(forKey: "column.git") == nil)
                #expect(fixture.defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey)?["git"] == nil)
                // Promotion of other eligible fields is allowed; status fields remain inherited.
                #expect((before["folderLayouts"] as? NSDictionary)?.isEqual(fixture.defaults.dictionary(forKey: "folderLayouts")) == true)
            }
            browser.acceptDetailsSearchContext(BrowseOptions())
            let fitContext = DetailsWidthEditContext(isCurrent: { true }, save: { _ in })
            await browser.fitDetailsColumns(columns: [.git], context: fitContext, yield: {})
            browser.editDetailsColumn(.git, visible: false)
            browser.editDetailsColumn(.git, visible: true)
            browser.setDateTimeFormat(.system)
            let finalReads = await statusReads.calls
            #expect(finalReads == initialReads)
            #expect(fixture.defaults.object(forKey: "column.git") == nil)
            browser.updateGit(nil)
            #expect(!browser.gitStatusColumnAvailable)
            browser.updateGit(statusSnapshot(root: fixture.root, entry: rows[0]))
            browser.suspendFolderSurface()
            #expect(!browser.gitStatusColumnAvailable)
            browser.resumeFolderSurface()
            browser.display(rows, directory: folder)
            browser.updateGit(statusSnapshot(root: fixture.root, entry: rows[0]))
            browser.displayHome(application: fixture.application)
            #expect(!browser.gitStatusColumnAvailable)
        }
    }

    @Test(arguments: [false, true])
    func pendingFailedCancelledNavigationRetainsStatusButAcceptedFolderClearsIt(companion: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let a = fixture.root.appendingPathComponent("A"), b = fixture.root.appendingPathComponent("B")
            let rows = try fixture.entries(in: a), nextRows = try fixture.entries(in: b)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            if companion { controller.openCompanion(.folder(a), readDirectory: source.operation) }
            else { controller.navigate(a) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let initial = await source.next()
            await initial.deliver(rows, finished: true); initial.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            await (companion ? controller.companion?.gitTask : controller.gitTask)?.value
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let snapshot = statusSnapshot(root: fixture.root, entry: rows[0])
            browser.updateGit(snapshot)
            for cancelled in [false, true] {
                if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
                let pending = await source.next()
                let task = companion ? controller.companion?.task : controller.listingTask
                #expect(browser.gitStatusColumnAvailable)
                #expect(browser.detailsPresentation().gitStatuses[rows[0].url.path]?.title == "Untracked")
                if cancelled {
                    task?.cancel()
                    pending.finish(CancellationError())
                } else { pending.finish(CocoaError(.fileReadNoPermission)) }
                await task?.value
                #expect(browser.gitStatusColumnAvailable)
            }
            browser.display(rows, directory: a)
            #expect(browser.gitStatusColumnAvailable)
            browser.updateGit(GitSnapshot(root: fixture.root, metadata: fixture.root.appendingPathComponent(".git"),
                branch: "fixture", author: nil, message: nil, committed: nil, changes: [:]))
            #expect(browser.detailsPresentation().text(rows[0], column: .git).isEmpty)
            browser.updateGit(snapshot)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let accepted = await source.next()
            await accepted.deliver(nextRows, finished: true); accepted.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            await (companion ? controller.companion?.gitTask : controller.gitTask)?.value
            #expect(!browser.gitStatusColumnAvailable)
            #expect(browser.detailsPresentation().text(nextRows[0], column: .git).isEmpty)
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.details, .gallery, .list, .columns])
    func desiredPromotionUsesCurrentAvailabilityAndPreservesHiddenUnknownWidths(mode: FileBrowser.ViewMode) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Promotion"), source = fixture.listing()
            let rows = try fixture.entries(in: folder)
            let controller = fixture.window(listing: source,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(rows, finished: true); request.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            let browser = controller.browser
            browser.updateGit(statusSnapshot(root: fixture.root, entry: rows[0]))
            browser.acceptDetailsWidths(["git": 345])
            browser.viewMode = mode
            #expect(browser.gitStatusColumnAvailable)
            #expect(browser.table.tableColumn(withIdentifier: .init("git"))?.isHidden == (mode != .details))
            let menu = try #require(controller.detailsColumnMenu())
            fixture.defaults.set(["git": 234, "future": "opaque"], forKey: DetailsSizingColumn.defaultsKey)
            browser.updateGit(nil)
            let desired = browser.desiredDetailsColumns
            try invokeStatusMenu(menu, "Git Status")
            #expect(browser.desiredDetailsColumns == desired)
            try invokeStatusMenu(menu, "Set Current Columns as Default")
            #expect(fixture.defaults.object(forKey: "column.git") == nil)
            #expect(fixture.defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey)?["git"] as? Int == 234)
            browser.updateGit(statusSnapshot(root: fixture.root, entry: rows[0]))
            try invokeStatusMenu(menu, "Set Current Columns as Default")
            #expect(fixture.defaults.bool(forKey: "column.git"))
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumnWidths["git"] == 345)
            #expect(fixture.defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey)?["future"] as? String == "opaque")
        }
    }

    @Test func latePrimaryDeliveryCannotAttachOldStatusToNewAcceptedFolder() async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let a = fixture.root.appendingPathComponent("Old"), b = fixture.root.appendingPathComponent("New")
            let rows = try fixture.entries(in: a), newRows = try fixture.entries(in: b)
            let source = fixture.listing()
            let controller = fixture.window(listing: source,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            controller.navigate(a)
            let first = await source.next()
            await first.deliver(rows, finished: true)
            first.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            let gate = StatusDeliveryGate()
            defer { gate.finish(nil) }
            controller.gitReader = { _ in await gate.read() }
            controller.refreshGit(nil)
            let oldDelivery = try #require(controller.gitTask)
            await gate.waitUntilEntered()
            controller.gitReader = { _ in nil }
            controller.navigate(b)
            let second = await source.next()
            await second.deliver(newRows, finished: true)
            second.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            gate.finish(statusSnapshot(root: a, entry: rows[0]))
            await oldDelivery.value
            #expect(controller.gitSnapshot == nil)
            #expect(!controller.browser.gitStatusColumnAvailable)
            #expect(controller.browser.detailsPresentation().text(newRows[0], column: .git).isEmpty)
        }
    }

}
}
