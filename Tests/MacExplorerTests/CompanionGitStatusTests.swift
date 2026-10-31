import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class CompanionStatusSource {
    @MainActor
    final class Request {
        let folder: URL
        let completion: CheckedContinuation<GitSnapshot?, any Error>
        var finished = false
        init(_ folder: URL, _ completion: CheckedContinuation<GitSnapshot?, any Error>) {
            self.folder = folder; self.completion = completion
        }
        func finish(_ snapshot: GitSnapshot? = nil, error: (any Error)? = nil) {
            guard !finished else { return }
            finished = true
            if let error { completion.resume(throwing: error) }
            else { completion.resume(returning: snapshot) }
        }
    }
    private(set) var requests: [Request] = []
    private var queued: [Request] = []
    private var waiter: CheckedContinuation<Request, Never>?
    func read(_ folder: URL) async throws -> GitSnapshot? {
        try await withCheckedThrowingContinuation { completion in
            let request = Request(folder, completion)
            requests.append(request)
            if let waiter { self.waiter = nil; waiter.resume(returning: request) }
            else { queued.append(request) }
        }
    }
    func next() async -> Request {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }
    func cancelAll() { for request in requests { request.finish(error: CancellationError()) } }
}

@MainActor
private final class CompanionStatusFixture {
    let details: DetailsWidthFixture
    let source = CompanionStatusSource()
    var panes: [CompanionPane] = []
    init(_ details: DetailsWidthFixture) { self.details = details }
    func window() -> ExplorerWindow {
        let controller = details.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        })
        controller.gitReader = { [source] folder in try await source.read(folder) }
        return controller
    }
    func open(_ controller: ExplorerWindow, _ folder: URL, listing: ControlledWidthListing) throws -> CompanionPane {
        controller.openCompanion(.folder(folder), readDirectory: listing.operation)
        let pane = try #require(controller.companion)
        pane.address.readFolders = { _, _ in [] }
        pane.reportError = { _ in }
        panes.append(pane)
        return pane
    }
    func cleanup() async {
        for pane in panes { pane.stop() }
        source.cancelAll()
        for pane in panes { await pane.drainGitStatus() }
    }
}

@MainActor
private func withCompanionStatusFixture(_ body: @MainActor (CompanionStatusFixture) async throws -> Void) async throws {
    try await withGlobalDetailsWidthFixture { details in
        let fixture = CompanionStatusFixture(details)
        do { try await body(fixture) }
        catch { await fixture.cleanup(); throw error }
        await fixture.cleanup()
    }
}

@MainActor
private func companionStatus(_ folder: URL, _ entry: FileEntry) -> GitSnapshot {
    GitSnapshot(root: folder, metadata: folder.appendingPathComponent(".git"), branch: "fixture",
        author: nil, message: nil, committed: nil,
        changes: [entry.url.path: GitChange(index: "?", worktree: "?")])
}

@MainActor
private func expectCompanionStatusCell(_ browser: FileBrowser, _ text: String) throws {
    #expect(browser.gitStatusColumnAvailable)
    let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "git" })
    #expect(!browser.table.tableColumns[column].isHidden)
    #expect(browser.table.tableColumns[column].sortDescriptorPrototype == nil)
    let cell = try #require(browser.table.view(atColumn: column, row: 0, makeIfNecessary: true) as? FileCell)
    #expect(cell.textField?.stringValue == "")
    #expect(cell.imageView?.image != nil)
    #expect(cell.toolTip == text)
    #expect(cell.accessibilityLabel() == text)
    #expect(cell.accessibilityValue() as? String == text)
    #expect(cell.accessibilityRole() == .image)
}

extension AppKitWindowTests {
@Suite @MainActor
struct CompanionGitStatusTests {
    @Test func restoredCompanionUsesConstructorReaderBeforeInitialListing() async throws {
        try await withDetailsWidthFixture { details in
            let folder = details.root.appendingPathComponent("RestoredRepository", isDirectory: true)
            let rows = try details.entries(in: folder)
            let probe = RestoredCompanionStatusProbe(companionStatus(folder, rows[0]))
            let saved = SavedTab(path: nil, options: BrowseOptions(), icons: false, companionPath: folder.path)
            let controller = details.window(saved: saved,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                gitReader: { folder in await probe.read(folder) })
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            await pane.task?.value
            await pane.gitTask?.value
            let folders = await probe.folders
            #expect(folders == [folder.standardizedFileURL])
            #expect(pane.gitSnapshot?.root == folder)
            try expectCompanionStatusCell(pane.browser, "Untracked")
        }
    }

    @Test func firstAcceptedListingDeliversStatusAndCoalescesConcurrentRefreshes() async throws {
        try await withCompanionStatusFixture { fixture in
            let folder = fixture.details.root.appendingPathComponent("Repository")
            let rows = try fixture.details.entries(in: folder)
            let listing = fixture.details.listing()
            let controller = fixture.window()
            let pane = try fixture.open(controller, folder, listing: listing)
            controller.gitReader = { _ in nil }
            let read = await listing.next()
            await read.deliver(rows, finished: true)
            read.finish()
            await pane.task?.value
            let status = await fixture.source.next()
            pane.refreshGit(); pane.refreshGit()
            #expect(fixture.source.requests.count == 1)
            status.finish(companionStatus(folder, rows[0]))
            await pane.gitTask?.value
            try expectCompanionStatusCell(pane.browser, "Untracked")
            #expect(fixture.source.requests.count == 1)
        }
    }

    @Test(arguments: [false, true])
    func pendingAndFailedOrCancelledNavigationRetainsAcceptedStatus(cancelled: Bool) async throws {
        try await withCompanionStatusFixture { fixture in
            let folder = fixture.details.root.appendingPathComponent("Accepted")
            let rows = try fixture.details.entries(in: folder)
            let listing = fixture.details.listing()
            let pane = try fixture.open(fixture.window(), folder, listing: listing)
            let first = await listing.next()
            await first.deliver(rows, finished: true); first.finish()
            await pane.task?.value
            let status = await fixture.source.next()
            status.finish(companionStatus(folder, rows[0])); await pane.gitTask?.value
            pane.navigate(fixture.details.root.appendingPathComponent("Unavailable"))
            let failed = await listing.next()
            try expectCompanionStatusCell(pane.browser, "Untracked")
            if cancelled { failed.finish(CancellationError()) }
            else { failed.finish(CocoaError(.fileReadNoPermission)) }
            await pane.task?.value
            #expect(pane.location == folder)
            try expectCompanionStatusCell(pane.browser, "Untracked")
        }
    }

    @Test func lateOldFolderCompletionCannotAttachToNewAcceptedFolder() async throws {
        try await withCompanionStatusFixture { fixture in
            let a = fixture.details.root.appendingPathComponent("A")
            let b = fixture.details.root.appendingPathComponent("B")
            let aRows = try fixture.details.entries(in: a)
            let bRows = try fixture.details.entries(in: b)
            let listing = fixture.details.listing()
            let pane = try fixture.open(fixture.window(), a, listing: listing)
            let first = await listing.next()
            await first.deliver(aRows, finished: true); first.finish(); await pane.task?.value
            let old = await fixture.source.next()
            let oldTask = pane.gitTask
            pane.navigate(b)
            let second = await listing.next()
            await second.deliver(bRows, finished: true); second.finish(); await pane.task?.value
            #expect(!pane.browser.gitStatusColumnAvailable)
            old.finish(companionStatus(a, aRows[0])); await oldTask?.value
            #expect(!pane.browser.gitStatusColumnAvailable)
            let current = await fixture.source.next()
            #expect(current.folder == b)
            current.finish(companionStatus(b, bRows[0])); await pane.gitTask?.value
            try expectCompanionStatusCell(pane.browser, "Untracked")
            #expect(fixture.source.requests.count == 2)
        }
    }

    @Test func refreshSourceFailurePreservesStatusAndNilSuppressesIt() async throws {
        try await withCompanionStatusFixture { fixture in
            let folder = fixture.details.root.appendingPathComponent("Repository")
            let rows = try fixture.details.entries(in: folder)
            let listing = fixture.details.listing()
            let pane = try fixture.open(fixture.window(), folder, listing: listing)
            let first = await listing.next()
            await first.deliver(rows, finished: true); first.finish(); await pane.task?.value
            let status = await fixture.source.next()
            status.finish(companionStatus(folder, rows[0])); await pane.gitTask?.value
            pane.refresh()
            let refresh = await listing.next()
            await refresh.deliver(rows, finished: true); refresh.finish(); await pane.task?.value
            let failure = await fixture.source.next()
            failure.finish(error: CocoaError(.fileReadNoPermission)); await pane.gitTask?.value
            try expectCompanionStatusCell(pane.browser, "Untracked")
            pane.refreshGit()
            let nonrepo = await fixture.source.next()
            nonrepo.finish(); await pane.gitTask?.value
            #expect(!pane.browser.gitStatusColumnAvailable)
        }
    }

    @Test(arguments: ["search", "recursive", "scope", "home", "closed", "stopped", "suspended", "eject", "release", "replace"])
    func excludedContextsRejectLateDelivery(context: String) async throws {
        try await withCompanionStatusFixture { fixture in
            let folder = fixture.details.root.appendingPathComponent("Repository")
            let rows = try fixture.details.entries(in: folder)
            let listing = fixture.details.listing()
            let controller = fixture.window()
            let pane = try fixture.open(controller, folder, listing: listing)
            let first = await listing.next()
            await first.deliver(rows, finished: true); first.finish(); await pane.task?.value
            let status = await fixture.source.next()
            let work = pane.gitTask
            switch context {
            case "search", "recursive":
                pane.options.query = context == "search" ? "File" : ""
                pane.options.recursive = context == "recursive"
                pane.refresh()
                let search = await listing.next()
                await search.deliver(rows, finished: true); search.finish(); await pane.task?.value
            case "scope":
                pane.navigate(.scopedTag(try ScopedTagLocation(tag: "Fixture", roots: [folder])))
            case "home": pane.navigate(.home)
            case "closed": pane.closePane()
            case "stopped": pane.stop()
            case "suspended": pane.browser.suspendFolderSurface()
            case "eject": pane.gitFolderExcluded = { _ in true }
            case "release": pane.releaseVolume(folder)
            default: controller.openCompanion(.home)
            }
            status.finish(companionStatus(folder, rows[0])); await work?.value
            #expect(pane.gitSnapshot == nil)
            #expect(fixture.source.requests.count == 1)
            pane.refreshGit()
            #expect(pane.gitTask == nil)
        }
    }

    @Test func ownedLocalRepositoryDeliversDefaultStatusCellsToBothPanesWithExactReadCounts() async throws {
        try await withCompanionStatusFixture { fixture in
            let folder = fixture.details.root.appendingPathComponent("LocalRepository")
            let rows = try fixture.details.entries(in: folder)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", folder.path, "init", "--template=", "--initial-branch=main"]
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": fixture.details.root.path,
                "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
            process.standardOutput = Pipe(); process.standardError = Pipe()
            try process.run(); process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            let probe = LocalCompanionStatusProbe()
            let primary = fixture.details.listing()
            let secondary = fixture.details.listing()
            let controller = fixture.details.window(listing: primary, commitFactory: {
                GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
            })
            controller.gitReader = { folder in try await probe.read(folder) }
            controller.navigate(folder)
            let first = await primary.next()
            await first.deliver(rows, finished: true); first.finish(); await controller.listingTask?.value
            await controller.gitTask?.value
            let pane = try fixture.open(controller, folder, listing: secondary)
            let second = await secondary.next()
            await second.deliver(rows, finished: true); second.finish(); await pane.task?.value
            await pane.gitTask?.value
            try expectCompanionStatusCell(controller.browser, "Untracked")
            try expectCompanionStatusCell(pane.browser, "Untracked")
            #expect(controller.browser.desiredDetailsColumns["created"] == false)
            #expect(pane.browser.desiredDetailsColumns["created"] == false)
            #expect(await probe.calls == 2)
        }
    }
}
}

private actor LocalCompanionStatusProbe {
    private let repository = GitRepository()
    private(set) var calls = 0
    func read(_ folder: URL) async throws -> GitSnapshot? {
        calls += 1
        return try await repository.inspect(folder)
    }
}

private actor RestoredCompanionStatusProbe {
    let snapshot: GitSnapshot
    private(set) var folders: [URL] = []
    init(_ snapshot: GitSnapshot) { self.snapshot = snapshot }
    func read(_ folder: URL) -> GitSnapshot {
        folders.append(folder.standardizedFileURL)
        return snapshot
    }
}
