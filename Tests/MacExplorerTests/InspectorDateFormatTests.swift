import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class InspectorVisibilityWindow: NSWindow {
    var surfaceVisible = true
    var surfaceOccluded = false
    var surfaceMinimized = false
    override var isVisible: Bool { surfaceVisible }
    override var isMiniaturized: Bool { surfaceMinimized }
    override var occlusionState: NSWindow.OcclusionState { surfaceOccluded ? [] : .visible }
}

@MainActor
private func inspectorStack(_ inspector: FileInspector) throws -> NSStackView {
    inspector.loadViewIfNeeded()
    return try #require(inspector.view.subviews.compactMap { $0 as? NSStackView }.first)
}

@MainActor
private final class InspectorListingProbe {
    let entries: [FileEntry]
    var reads = 0
    init(_ entries: [FileEntry]) { self.entries = entries }
    var operation: DirectoryReadOperation {
        { [self] _, _, receive in
            let rows = await snapshot()
            await receive(DirectorySnapshot(entries: rows, finished: true, skipped: 0))
        }
    }
    private func snapshot() -> [FileEntry] { reads += 1; return entries }
}

extension AppKitWindowTests {
@Suite @MainActor
struct InspectorDateFormatTests {
    @Test(arguments: DateTimeFormat.allCases)
    func preloadSelectionAndChoiceSurviveLoading(format: DateTimeFormat) async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("Preload")).first)
            let now = entry.modified.addingTimeInterval(5)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 3600)!)
            var icons = 0
            let inspector = FileInspector(dateTimeFormat: format, dateRenderer: renderer, dateNow: { now }, readIcon: { _ in
                icons += 1; return NSImage(size: NSSize(width: 16, height: 16))
            })
            inspector.update([entry])
            #expect(!inspector.isViewLoaded && icons == 0)
            #expect(inspector.entries == [entry] && inspector.dateTimeFormat == format)
            let stack = try inspectorStack(inspector)
            let metadata = try #require(stack.arrangedSubviews[2] as? NSTextField)
            let snapshot = renderer.snapshot(format: format, now: now)
            #expect(metadata.stringValue.contains("Modified\n" + snapshot.longString(from: entry.modified)))
            #expect(metadata.stringValue.contains("Created\n" + snapshot.longString(from: entry.created)))
            #expect(icons == 1)
            let beforeLoad = FileInspector(dateRenderer: renderer, dateNow: { now }, readIcon: { _ in NSImage() })
            beforeLoad.update([entry])
            beforeLoad.setDateTimeFormat(format)
            #expect(!beforeLoad.isViewLoaded)
            let other = try inspectorStack(beforeLoad)
            #expect((other.arrangedSubviews[2] as? NSTextField)?.stringValue == metadata.stringValue)
        }
    }

    @Test func cachedProjectionPreservesMetadataGitTagsControlsAndReplacement() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Cached")
            let initial = try fixture.entries(in: folder)
            try FileTags.write([FileTag("Review")], to: initial[0].url)
            let first = try FileEntry(url: initial[0].url)
            let second = initial[1]
            let git = GitSnapshot(root: folder, metadata: folder.appendingPathComponent(".git"), branch: "inspector-fixture", author: "Author", message: "Cached message", committed: nil, changes: [:])
            var icons = 0
            var now = first.modified.addingTimeInterval(5)
            let inspector = FileInspector(dateNow: { now }, readIcon: { _ in icons += 1; return NSImage() })
            inspector.update([first], git: git)
            let stack = try inspectorStack(inspector)
            let metadata = try #require(stack.arrangedSubviews[2] as? NSTextField)
            let heading = try #require(stack.arrangedSubviews[1] as? NSTextField)
            let preview = try #require(stack.arrangedSubviews[3] as? NSButton)
            let icon = try #require(stack.arrangedSubviews[0] as? NSImageView).image
            let suffix = try #require(metadata.stringValue.range(of: "\n\nLocation\n")).lowerBound
            let retained = String(metadata.stringValue[suffix...])
            #expect(retained.contains("Tags\nReview") && retained.contains("Git\ninspector-fixture"))
            let window = InspectorVisibilityWindow(contentViewController: inspector)
            window.isReleasedWhenClosed = false
            defer { inspector.closePresentation(); window.contentViewController = nil; window.close() }
            inspector.viewDidAppear()
            let generation = try #require(inspector.dateClockGeneration)
            try FileManager.default.moveItem(at: first.url, to: folder.appendingPathComponent("Aside.txt"))
            now = now.addingTimeInterval(10)
            inspector.dateClockTick(generation: generation)
            for format in DateTimeFormat.allCases {
                inspector.setDateTimeFormat(format)
                #expect(metadata.stringValue.hasSuffix(retained))
                #expect(heading.stringValue == first.name && preview.isEnabled)
                #expect((stack.arrangedSubviews[0] as? NSImageView)?.image === icon)
                #expect(inspector.entries == [first] && inspector.git?.branch == git.branch)
            }
            #expect(icons == 1 && stack.arrangedSubviews.count == 4)
            inspector.update([second])
            let replacement = metadata.stringValue
            inspector.dateClockTick(generation: generation)
            #expect(metadata.stringValue == replacement && heading.stringValue == second.name)
            #expect(!metadata.stringValue.contains("Cached message"))
            inspector.update(initial)
            #expect(heading.stringValue == "2 items selected" && preview.isEnabled)
            #expect(!metadata.stringValue.contains("Modified") && !inspector.dateClockIsRunning)
            inspector.update([])
            #expect(heading.stringValue == "Select an item" && !preview.isEnabled)
            #expect(metadata.stringValue == "Select a file or folder to see its details.")
            inspector.dateClockTick(generation: generation)
            #expect(inspector.entries.isEmpty && !inspector.dateClockIsRunning)
        }
    }

    @Test func visibilityGenerationCloseAndWeakLifetime() async throws {
        try await withDetailsWidthFixture { fixture in
            let entries = try fixture.entries(in: fixture.root.appendingPathComponent("Clock"))
            weak var released: FileInspector?
            do {
                var now = entries[0].modified.addingTimeInterval(5)
                let inspector = FileInspector(dateNow: { now }, readIcon: { _ in NSImage() })
                inspector.update([entries[0]])
                let window = InspectorVisibilityWindow(contentViewController: inspector)
                window.isReleasedWhenClosed = false
                var expanded = true
                inspector.presentationAllowed = { expanded }
                inspector.viewDidAppear()
                let original = try #require(inspector.dateClockGeneration)
                for state in ["hidden", "occluded", "miniaturized", "collapsed"] {
                    window.surfaceVisible = state != "hidden"
                    window.surfaceOccluded = state == "occluded"
                    window.surfaceMinimized = state == "miniaturized"
                    expanded = state != "collapsed"
                    NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                    #expect(!inspector.dateClockIsRunning)
                    window.surfaceVisible = true; window.surfaceOccluded = false; window.surfaceMinimized = false; expanded = true
                    inspector.synchronizeDateClock()
                    #expect(inspector.dateClockIsRunning && inspector.dateClockGeneration != original)
                }
                let stack = try inspectorStack(inspector)
                let metadata = try #require(stack.arrangedSubviews[2] as? NSTextField)
                let before = metadata.stringValue
                now = now.addingTimeInterval(10)
                inspector.dateClockTick(generation: original)
                #expect(metadata.stringValue == before)
                inspector.viewDidDisappear()
                #expect(!inspector.dateClockIsRunning)
                inspector.viewDidAppear()
                #expect(inspector.dateClockIsRunning)
                inspector.view.isHidden = true
                #expect(!inspector.dateClockIsRunning)
                inspector.view.isHidden = false
                #expect(inspector.dateClockIsRunning)
                for format in [DateTimeFormat.system, .universal] {
                    inspector.setDateTimeFormat(format)
                    #expect(!inspector.dateClockIsRunning)
                }
                inspector.setDateTimeFormat(.application)
                inspector.update(entries)
                #expect(!inspector.dateClockIsRunning)
                inspector.update([entries[1]])
                let replaced = try #require(inspector.dateClockGeneration)
                inspector.update([])
                inspector.dateClockTick(generation: replaced)
                #expect(!inspector.dateClockIsRunning)
                inspector.update([entries[0]])
                NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
                inspector.viewDidAppear()
                inspector.synchronizeDateClock()
                #expect(!inspector.dateClockIsRunning)
                released = inspector
                window.contentViewController = nil
                window.close()
            }
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            #expect(released == nil)
        }
    }

    @Test func applicationRoutesExplicitKeyToAllWindowsAndKeepsActivePaneSelection() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Windows")
            let entries = try fixture.entries(in: folder)
            let listing = InspectorListingProbe(entries)
            UserDefaults.standard.set("system", forKey: DateTimeFormat.preferenceKey)
            fixture.defaults.set("universal", forKey: DateTimeFormat.preferenceKey)
            let factory: GitCommitDetails.Factory = { GitCommitDetails(reader: { _, _, _ in nil }) }
            let first = fixture.window(commitFactory: factory, readDirectory: listing.operation)
            let second = fixture.window(commitFactory: factory, readDirectory: listing.operation)
            for owner in [first, second] {
                #expect(owner.inspector.dateTimeFormat == .universal)
                owner.navigate(folder)
                await owner.listingTask?.value
                await owner.gitTask?.value
                owner.browser.select(urls: [entries[0].url])
            }
            second.openCompanion(.folder(folder), readDirectory: listing.operation)
            let pane = try #require(second.companion)
            pane.address.readFolders = { _, _ in [] }
            await pane.task?.value
            pane.browser.select(urls: [entries[1].url])
            pane.activate?()
            #expect(second.inspector.entries == [entries[1]])
            second.toggleInspector(nil)
            #expect(second.inspector.entries == [entries[1]])
            let reads = listing.reads
            let primaryRows = second.browser.entries
            let companionRows = pane.browser.entries
            let primarySelection = second.browser.selected
            let companionSelection = pane.browser.selected
            let options = second.options
            let companionOptions = pane.options
            let saved = second.saved
            let widths = second.browser.table.tableColumns.map(\.width)
            let fit = second.browser.automaticDetailsFitTask
            let history = second.history.location
            let identity = second.navigationIdentity
            let git = second.gitSnapshot?.branch
            let metadata = try #require(try inspectorStack(second.inspector).arrangedSubviews[2] as? NSTextField)
            let before = metadata.stringValue
            fixture.defaults.set("application", forKey: DateTimeFormat.preferenceKey)
            second.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showSidebar")
            #expect(second.inspector.dateTimeFormat == .universal && metadata.stringValue == before)
            for format in DateTimeFormat.allCases {
                fixture.defaults.set(format.rawValue, forKey: DateTimeFormat.preferenceKey)
                fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DateTimeFormat.preferenceKey)
                #expect(first.inspector.dateTimeFormat == format && second.inspector.dateTimeFormat == format)
                #expect(second.inspector.entries == [entries[1]])
            }
            #expect(listing.reads == reads)
            #expect(second.browser.entries == primaryRows && pane.browser.entries == companionRows)
            #expect(second.browser.selected == primarySelection && pane.browser.selected == companionSelection)
            #expect(second.options == options && pane.options == companionOptions)
            #expect(second.saved.path == saved.path && second.saved.viewMode == saved.viewMode)
            #expect(second.browser.table.tableColumns.map(\.width) == widths)
            #expect(second.browser.automaticDetailsFitTask == fit)
            #expect(second.history.location == history && second.navigationIdentity == identity && second.gitSnapshot?.branch == git)
            second.secondaryIsActive = false
            #expect(second.inspector.entries == [entries[0]])
            second.inspectorItem.isCollapsed = true
            #expect(!second.inspector.dateClockIsRunning)
            second.secondaryIsActive = true
            second.toggleInspector(nil)
            #expect(second.inspector.entries == [entries[1]])
            second.clearFilePresentation()
            #expect(second.inspector.entries.isEmpty && !second.inspector.dateClockIsRunning)
        }
    }

    @Test func nativeTabEligibilityRejectsInactiveTabWithoutKeyFocusAssumptions() async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("NativeTabs")).first)
            let inspector = FileInspector(readIcon: { _ in NSImage() })
            inspector.update([entry])
            let window = InspectorVisibilityWindow(contentViewController: inspector)
            let other = InspectorVisibilityWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            other.isReleasedWhenClosed = false
            defer {
                inspector.closePresentation()
                window.contentViewController = nil
                other.close()
                window.close()
            }
            window.addTabbedWindow(other, ordered: .above)
            let group = try #require(window.tabGroup)
            group.selectedWindow = window
            inspector.viewDidAppear()
            let first = try #require(inspector.dateClockGeneration)
            group.selectedWindow = other
            inspector.dateClockTick(generation: first)
            #expect(!inspector.dateClockIsRunning)
            group.selectedWindow = window
            inspector.viewDidAppear()
            #expect(inspector.dateClockIsRunning && inspector.dateClockGeneration != first)
            window.contentViewController = nil
            #expect(!inspector.dateClockIsRunning)
        }
    }
}
}

extension AppKitWindowTests.InspectorDateFormatTests {
    @Test func distinctCapturedDatesSurviveBackingFileReplacement() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = try fixture.folder("DistinctDates")
            let url = folder.appendingPathComponent("Original.txt")
            try #require(FileManager.default.createFile(atPath: url.path, contents: Data("Original".utf8)))
            let created = try #require(ISO8601DateFormatter().date(from: "2000-01-02T08:00:00Z"))
            let modified = try #require(ISO8601DateFormatter().date(from: "2001-02-03T04:05:06+05:30"))
            try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified], ofItemAtPath: url.path)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attributes[.creationDate] as? Date == created)
            #expect(attributes[.modificationDate] as? Date == modified)
            let entry = try FileEntry(url: url)
            let zone = try #require(TimeZone(identifier: "Asia/Kolkata"))
            let locale = Locale(identifier: "en_US_POSIX")
            let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
            var icons = 0
            let inspector = FileInspector(dateTimeFormat: .universal, dateRenderer: renderer,
                dateNow: { Date(timeIntervalSince1970: 2_000_000_000) }, readIcon: { _ in icons += 1; return NSImage() })
            defer { inspector.closePresentation() }
            inspector.update([entry])
            let metadata = try #require(try inspectorStack(inspector).arrangedSubviews[2] as? NSTextField)
            #expect(metadata.stringValue.contains("Modified\n2001-02-03 04:05:06"))
            #expect(metadata.stringValue.contains("Created\n2000-01-02 13:30:00"))
            try FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("Captured.txt"))
            try #require(FileManager.default.createFile(atPath: url.path, contents: Data("Replacement".utf8)))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: url.path)
            let replacement = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(replacement[.modificationDate] as? Date != modified)
            for format in DateTimeFormat.allCases {
                inspector.setDateTimeFormat(format)
                let date = DateFormatter()
                date.locale = locale; date.timeZone = zone
                let time = DateFormatter()
                time.locale = locale; time.timeZone = zone; time.timeStyle = .short
                switch format {
                case .application: date.dateStyle = .full
                case .system: date.dateStyle = .short; date.timeStyle = .short
                case .universal:
                    date.calendar = Calendar(identifier: .gregorian)
                    date.dateFormat = "yyyy-MM-dd HH:mm:ss"
                }
                for (name, value) in [("Modified", modified), ("Created", created)] {
                    let expected = date.string(from: value) + (format == .application ? " " + time.string(from: value) : "")
                    #expect(metadata.stringValue.contains(name + "\n" + expected))
                }
                #expect(inspector.entries == [entry] && icons == 1)
            }
        }
    }
}
