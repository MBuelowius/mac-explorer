import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func previewCloseLabels(_ view: NSView) -> [String] {
    view.subviews.flatMap { child -> [String] in
        if let field = child as? NSTextField { return [field.stringValue] }
        return previewCloseLabels(child)
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct PreviewCloseAdmissionTests {
    @Test func retainedPrimarySelectionCannotReviveClosedOwnersAttachedPreview() async throws {
        try await withDetailsWidthFixture { fixture in
            fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            let empty: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let owner = fixture.window(saved: nil,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }) }, readDirectory: empty)
            var availabilityReads: [URL] = []
            var contentLoads: [URL] = []
            var closedSessions: [Int] = []
            var sessionViews: [NSView] = []
            owner.filePreview.availability = { url in
                availabilityReads.append(url)
                return .local
            }
            owner.filePreview.makeContent = { url, container in
                contentLoads.append(url)
                let session = contentLoads.count
                let view = NSView()
                sessionViews.append(view)
                container.addSubview(view)
                return QuickLookPreviewContent(view: view) { closedSessions.append(session) }
            }
            defer { owner.filePreview.clearPreview() }
            owner.browser.setAutomaticallyFitsDetailsColumns(false)
            owner.navigate(fixture.root)
            let listing = try #require(owner.listingTask)
            await listing.value
            let git = owner.gitTask
            await git?.value

            // The cached entry has no backing file; Preview availability and content stay fake.
            // Inspector/browser icons still use native resolution for this fixture URL.
            // This test does not establish native icon-rendering behavior.
            let url = fixture.root.appendingPathComponent("Cached preview admission.txt")
            let entry = FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 128, modified: Date(timeIntervalSince1970: 981_173_106),
                created: Date(timeIntervalSince1970: 946_800_000), kind: "Cached fixture kind",
                typeIdentifier: "public.data", tags: [])
            owner.browser.display([entry], directory: fixture.root)
            let search = try #require(owner.search.searchField as? PaneSearchField)
            let activatePrimary = try #require(search.activate)
            activatePrimary()
            owner.browser.select(urls: [entry.url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")

            let window = try #require(owner.window)
            let shell = try #require(window.contentViewController)
            let previewItem = try #require(owner.splits.splitViewItems.first { $0.viewController === owner.filePreview })
            try #require(!owner.isClosed && !owner.secondaryIsActive && !previewItem.isCollapsed)
            try #require(owner.browser.view.window === window && owner.filePreview.view.window === window)
            try #require(owner.browser.selected == [entry] && owner.commandSelection == [entry])
            try #require(owner.inspector.entries == [entry])
            try #require(owner.browser.acceptedColumnFolder == fixture.root.standardizedFileURL)
            try #require(owner.history.location == .folder(fixture.root.standardizedFileURL))
            try #require(previewCloseLabels(owner.filePreview.view).contains(entry.name))
            try #require(!availabilityReads.isEmpty && !contentLoads.isEmpty)
            try #require(availabilityReads.allSatisfy { $0 == entry.url })
            try #require(contentLoads.allSatisfy { $0 == entry.url })
            try #require(sessionViews.filter { $0.superview != nil }.count == 1)
            try #require(closedSessions.count == contentLoads.count - 1)
            let retainedSelectionChanged = try #require(owner.browser.selectionChanged)
            let selection = owner.browser.selected
            let history = owner.history
            let directory = owner.browser.acceptedColumnFolder

            // The fixture app's termination admission avoids remove's untracked tab-header Task.
            // This does not terminate NSApp or replace the owner's close boundary below.
            try #require(fixture.application.ejecting.isEmpty && !fixture.application.isOperating)
            try #require(fixture.application.applicationShouldTerminate(NSApp) == .terminateNow)
            let pending = [owner.listingTask, owner.gitTask, owner.browser.detailsFitTask,
                owner.browser.automaticDetailsFitTask].compactMap { $0 } + Array(owner.address.folderTasks.values)
            do {
                owner.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))

                // Setup must prove teardown while preserving the same attached owner shell.
                try #require(owner.isClosed)
                try #require(!fixture.application.controllers.contains { $0 === owner })
                try #require(owner.window === window && window.contentViewController === shell)
                try #require(owner.browser.view.window === window && owner.filePreview.view.window === window)
                try #require(!previewItem.isCollapsed && owner.inspector.entries.isEmpty)
                try #require(!owner.filePreview.dateClockIsRunning && !owner.inspector.dateClockIsRunning)
                try #require(sessionViews.allSatisfy { $0.superview == nil })
                try #require(closedSessions.count == contentLoads.count && Set(closedSessions).count == closedSessions.count)
                let clearedLabels = previewCloseLabels(owner.filePreview.view)
                try #require(clearedLabels.contains("Select a file to preview") && !clearedLabels.contains(entry.name))
                let readsAfterClose = availabilityReads
                let loadsAfterClose = contentLoads
                let closesAfterClose = closedSessions

                // Redeliver the actual captured closure without selecting, detaching, or reopening.
                // Native late-event reachability is outside this deterministic admission test.
                retainedSelectionChanged([entry])

                #expect(availabilityReads == readsAfterClose)
                #expect(contentLoads == loadsAfterClose)
                #expect(closedSessions == closesAfterClose)
                #expect(previewCloseLabels(owner.filePreview.view) == clearedLabels)
                #expect(owner.inspector.entries.isEmpty)
                #expect(sessionViews.allSatisfy { $0.superview == nil })
                #expect(owner.isClosed && owner.window === window && window.contentViewController === shell)
                #expect(owner.filePreview.view.window === window && !previewItem.isCollapsed)
                #expect(owner.browser.selected == selection && owner.history == history)
                #expect(owner.browser.acceptedColumnFolder == directory)
            } catch {
                for task in pending { task.cancel() }
                for task in pending { await task.value }
                throw error
            }
            for task in pending { task.cancel() }
            for task in pending { await task.value }
            // The shared fixture drains commit work and remaining owner tasks before restoring globals.
        }
    }
}
}
