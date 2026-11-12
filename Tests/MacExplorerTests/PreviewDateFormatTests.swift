import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func previewDateDescendants(_ view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + previewDateDescendants($0) }
}

@MainActor
private func previewDateText(_ view: NSView) -> String {
    previewDateDescendants(view).compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n")
}

private func previewDateEntry(_ name: String, root: URL, placeholder: Bool = false) -> FileEntry {
    let url = root.appendingPathComponent(name)
    return FileEntry(url: url, id: url.path, name: name, isDirectory: false, isPackage: false,
        isSymbolicLink: false, isPlaceholder: placeholder, size: 12,
        modified: Date(timeIntervalSince1970: 981_173_106), created: Date(timeIntervalSince1970: 946_800_000),
        kind: "Test file", typeIdentifier: "public.data", tags: [])
}

@MainActor
private final class PreviewDateProbe {
    var reads = 0
    var loads = 0
    var closes = 0
    var icons = 0
    var fresh: QuickLookPreviewContent.Availability = .local
    var metadataFails = false
    var backendFails = false
    var counts: [Int] { [reads, loads, closes, icons] }
    func install(_ pane: FilePreviewPane) {
        pane.availability = { [self] _ in try read() }
        pane.makeContent = { [self] _, container in make(in: container) }
    }
    func install(_ gallery: FileGalleryPreview) {
        gallery.availability = { [self] _ in try read() }
        gallery.makeContent = { [self] _, container in make(in: container) }
        gallery.iconForFile = { [self] _ in icons += 1; return nil }
    }
    private func read() throws -> QuickLookPreviewContent.Availability {
        reads += 1
        if metadataFails { throw CocoaError(.fileReadNoPermission) }
        return fresh
    }
    private func make(in container: NSView) -> QuickLookPreviewContent? {
        loads += 1
        if backendFails { return nil }
        let view = NSView()
        container.addSubview(view)
        return QuickLookPreviewContent(view: view) { [self] in closes += 1 }
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct PreviewDateFormatTests {
    @Test func explicitSettingsProjectCachedDatesInBothOwnerRoutes() async throws {
        try await withDetailsWidthFixture { fixture in
            fixture.defaults.set("system", forKey: DateTimeFormat.preferenceKey)
            let entries = [previewDateEntry("Primary", root: fixture.root), previewDateEntry("Companion", root: fixture.root)]
            let empty: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let owner = fixture.window(commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }) }, readDirectory: empty)
            owner.navigate(fixture.root)
            await owner.listingTask?.value
            let probe = PreviewDateProbe()
            probe.install(owner.filePreview)
            #expect(owner.filePreview.dateTimeFormat == .system)
            owner.navigate(fixture.root)
            await owner.listingTask?.value
            await owner.gitTask?.value
            owner.browser.viewMode = .gallery
            let primaryGallery = try #require(previewDateDescendants(owner.browser.view).compactMap { $0 as? FileGalleryPreview }.first)
            probe.install(primaryGallery)
            owner.openCompanion(.folder(fixture.root), readDirectory: empty)
            let companion = try #require(owner.companion)
            companion.address.readFolders = { _, _ in [] }
            await companion.task?.value
            companion.browser.viewMode = .gallery
            let secondaryGallery = try #require(previewDateDescendants(companion.browser.view).compactMap { $0 as? FileGalleryPreview }.first)
            probe.install(secondaryGallery)
            defer {
                owner.filePreview.closePresentation()
                owner.filePreview.clearPreview()
                primaryGallery.clearPreview(); secondaryGallery.clearPreview()
            }
            owner.browser.display([entries[0]], directory: fixture.root)
            companion.browser.display([entries[1]], directory: fixture.root)
            owner.browser.select(urls: [entries[0].url])
            companion.browser.select(urls: [entries[1].url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            let renderer = DateLabelRenderer()
            for secondary in [false, true] {
                owner.secondaryIsActive = secondary
                let entry = entries[secondary ? 1 : 0]
                owner.commandBrowser.select(urls: [entry.url])
                let baseline = probe.counts
                for format in [DateTimeFormat.universal, .system, .universal] {
                    fixture.defaults.set(format.rawValue, forKey: DateTimeFormat.preferenceKey)
                    fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DateTimeFormat.preferenceKey)
                    let snapshot = renderer.snapshot(format: format, now: Date())
                    #expect(previewDateText(owner.filePreview.view).contains("Created: " + snapshot.longString(from: entry.created)))
                    #expect(previewDateText(owner.filePreview.view).contains("Modified: " + snapshot.longString(from: entry.modified)))
                    for (gallery, cached) in [(primaryGallery, entries[0]), (secondaryGallery, entries[1])] {
                        #expect(previewDateText(gallery).contains("Modified " + snapshot.string(from: cached.modified)))
                    }
                    #expect(probe.counts == baseline)
                    #expect(owner.browser.selected == [entries[0]] && companion.browser.selected == [entries[1]])
                }
            }
        }
    }
}
}

@MainActor
private final class PreviewDateVisibilityWindow: NSWindow {
    var surfaceVisible = true
    var surfaceOccluded = false
    var surfaceMinimized = false
    override var isVisible: Bool { surfaceVisible }
    override var isMiniaturized: Bool { surfaceMinimized }
    override var occlusionState: NSWindow.OcclusionState { surfaceOccluded ? [] : .visible }
}

extension AppKitWindowTests.PreviewDateFormatTests {
    @Test(arguments: DateTimeFormat.allCases)
    func controlledFormatsAndPreloadSettings(format: DateTimeFormat) async throws {
        try await withDetailsWidthFixture { fixture in
            fixture.defaults.set(format.rawValue, forKey: DateTimeFormat.preferenceKey)
            let empty: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let owner = fixture.window(commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }) }, readDirectory: empty)
            #expect(owner.filePreview.dateTimeFormat == format)
            defer { owner.filePreview.closePresentation() }
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 3600)!)
            let entry = previewDateEntry("Cached", root: fixture.root)
            let now = entry.modified.addingTimeInterval(5)
            let pane = FilePreviewPane(dateTimeFormat: .system, dateRenderer: renderer, dateNow: { now })
            let probe = PreviewDateProbe()
            probe.install(pane)
            #expect(pane.dateTimeFormat == .system)
            pane.setDateTimeFormat(format)
            #expect(!pane.isViewLoaded && probe.counts == [0, 0, 0, 0])
            pane.updateSelection([entry])
            defer { pane.closePresentation(); pane.clearPreview() }
            let snapshot = renderer.snapshot(format: format, now: now)
            #expect(previewDateText(pane.view).contains("Created: " + snapshot.longString(from: entry.created)))
            #expect(previewDateText(pane.view).contains("Modified: " + snapshot.longString(from: entry.modified)))
            let gallery = FileGalleryPreview(frame: .zero, dateSnapshot: snapshot)
            probe.install(gallery)
            gallery.display([entry])
            defer { gallery.clearPreview() }
            #expect(previewDateText(gallery).contains("Modified " + snapshot.string(from: entry.modified)))
            #expect(probe.counts == [0, 0, 0, 1])
            #expect(!pane.dateClockIsRunning)
        }
    }

    @Test func paneClockVisibilityClearReplacementAndPermanentClose() async throws {
        try await withDetailsWidthFixture { fixture in
            let first = previewDateEntry("First", root: fixture.root)
            let second = previewDateEntry("Second", root: fixture.root)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            var now = first.modified.addingTimeInterval(5)
            let pane = FilePreviewPane(dateRenderer: renderer, dateNow: { now })
            let probe = PreviewDateProbe()
            probe.install(pane)
            let window = PreviewDateVisibilityWindow(contentViewController: pane)
            window.isReleasedWhenClosed = false
            defer { pane.closePresentation(); pane.clearPreview(); window.contentViewController = nil; window.close() }
            pane.viewDidAppear()
            pane.updateSelection([first])
            let original = try #require(pane.dateClockGeneration)
            let baseline = probe.counts
            #expect(probe.reads > 0 && probe.loads > 0)
            let before = previewDateText(pane.view)
            now = now.addingTimeInterval(10)
            pane.dateClockTick(generation: original)
            #expect(previewDateText(pane.view) != before && probe.counts == baseline)
            #expect(previewDateText(pane.view).contains("Modified: " + renderer.snapshot(format: .application, now: now).longString(from: first.modified)))
            var expanded = true
            pane.presentationAllowed = { expanded }
            for state in ["hidden", "occluded", "minimized", "collapsed"] {
                window.surfaceVisible = state != "hidden"
                window.surfaceOccluded = state == "occluded"
                window.surfaceMinimized = state == "minimized"
                expanded = state != "collapsed"
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                #expect(!pane.dateClockIsRunning)
                window.surfaceVisible = true; window.surfaceOccluded = false; window.surfaceMinimized = false; expanded = true
                pane.synchronizeDateClock()
                #expect(pane.dateClockIsRunning && pane.dateClockGeneration != original)
            }
            pane.view.isHidden = true
            #expect(!pane.dateClockIsRunning)
            pane.view.isHidden = false
            #expect(pane.dateClockIsRunning && probe.counts == baseline)
            for format in [DateTimeFormat.system, .universal] {
                pane.setDateTimeFormat(format)
                #expect(!pane.dateClockIsRunning)
            }
            pane.setDateTimeFormat(.application)
            pane.updateSelection([second])
            let replacement = previewDateText(pane.view)
            now = now.addingTimeInterval(10)
            pane.dateClockTick(generation: original)
            #expect(previewDateText(pane.view) == replacement)
            pane.updateSelection([first, second])
            #expect(!pane.dateClockIsRunning)
            pane.updateSelection([])
            #expect(!pane.dateClockIsRunning && !previewDateText(pane.view).contains("Created:"))
            pane.updateSelection([first])
            pane.clearPreview()
            let cleared = probe.counts
            pane.view.isHidden = true; pane.view.isHidden = false
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
            pane.synchronizeDateClock()
            #expect(!pane.dateClockIsRunning && probe.counts == cleared)
            pane.viewDidAppear()
            #expect(!pane.dateClockIsRunning)
            pane.updateSelection([first])
            #expect(pane.dateClockIsRunning)
            pane.viewDidDisappear()
            #expect(!pane.dateClockIsRunning)
            pane.viewDidAppear()
            #expect(pane.dateClockIsRunning)
            NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
            pane.viewDidAppear(); pane.updateSelection([second]); pane.synchronizeDateClock()
            #expect(!pane.dateClockIsRunning)
        }
    }

    @Test func projectionPreservesCloudConsentAndAllFailureNotices() async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = previewDateEntry("Status", root: fixture.root)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let now = entry.modified.addingTimeInterval(5)
            let pane = FilePreviewPane(dateRenderer: renderer, dateNow: { now })
            let gallery = FileGalleryPreview(frame: .zero, dateSnapshot: renderer.snapshot(format: .application, now: now))
            let probe = PreviewDateProbe()
            probe.install(pane); probe.install(gallery)
            let host = NSViewController()
            host.view = NSView()
            let window = PreviewDateVisibilityWindow(contentViewController: host)
            window.isReleasedWhenClosed = false
            host.view.addSubview(pane.view); host.view.addSubview(gallery)
            defer {
                pane.closePresentation(); pane.clearPreview(); gallery.clearPreview()
                window.contentViewController = nil; window.close()
            }
            pane.viewDidAppear()
            for status in ["cloud", "metadata", "backend", "local"] {
                probe.fresh = status == "cloud" ? .downloadRequired : .local
                probe.metadataFails = status == "metadata"
                probe.backendFails = status == "backend"
                pane.updateSelection([entry]); gallery.display([entry])
                let consent = try #require(previewDateDescendants(pane.view).compactMap { $0 as? NSButton }.first { $0.title == "Download and Preview" })
                let consentHidden = consent.isHidden
                let paneMessage = previewDateDescendants(pane.view).compactMap { $0 as? NSTextField }.filter { !$0.stringValue.contains("Created:") }.map(\.stringValue)
                let galleryNotice = previewDateText(gallery).split(separator: "\n").dropFirst(2).map(String.init)
                let baseline = probe.counts
                for format in DateTimeFormat.allCases {
                    pane.setDateTimeFormat(format)
                    gallery.setDateSnapshot(renderer.snapshot(format: format, now: now))
                    if let generation = pane.dateClockGeneration { pane.dateClockTick(generation: generation) }
                    #expect(consent.isHidden == consentHidden)
                    #expect(previewDateDescendants(pane.view).compactMap { $0 as? NSTextField }.filter { !$0.stringValue.contains("Created:") }.map(\.stringValue) == paneMessage)
                    #expect(previewDateText(gallery).split(separator: "\n").dropFirst(2).map(String.init) == galleryNotice)
                    #expect(probe.counts == baseline)
                }
                #expect(consentHidden == (status != "cloud"))
                if status == "cloud" {
                    #expect(previewDateText(gallery).contains("stored in the cloud"))
                    _ = NSApp.sendAction(try #require(consent.action), to: consent.target, from: consent)
                    #expect(consent.isHidden)
                    let granted = probe.counts
                    for format in DateTimeFormat.allCases {
                        pane.setDateTimeFormat(format)
                        if let generation = pane.dateClockGeneration { pane.dateClockTick(generation: generation) }
                        #expect(consent.isHidden && probe.counts == granted)
                    }
                }
                if status == "metadata" { #expect(previewDateText(gallery).contains("cloud availability could not be checked")) }
                if status == "backend" { #expect(previewDateText(gallery).contains("Quick Look is unavailable")) }
            }
        }
    }

    @Test func galleryUsesBrowserClockAndSelectionWithoutContentWorkOnTicks() async throws {
        try await withDetailsWidthFixture { fixture in
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let entries = [previewDateEntry("One", root: fixture.root), previewDateEntry("Two", root: fixture.root)]
            var now = entries[0].modified.addingTimeInterval(5)
            let browser = FileBrowser(commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }) }, dateRenderer: renderer, dateNow: { now })
            fixture.track(browser)
            browser.home.standardLocations = { [] }
            browser.setDateTimeFormat(.universal)
            #expect(!browser.isViewLoaded)
            browser.viewMode = .gallery
            browser.loadViewIfNeeded()
            let gallery = try #require(previewDateDescendants(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
            let probe = PreviewDateProbe()
            probe.install(gallery)
            browser.display(entries, directory: fixture.root)
            let window = PreviewDateVisibilityWindow(contentViewController: browser)
            window.isReleasedWhenClosed = false
            defer { browser.suspendFolderSurface(); window.contentViewController = nil; window.close() }
            browser.select(urls: [entries[0].url])
            #expect(previewDateText(gallery).contains("Modified " + renderer.snapshot(format: .universal, now: now).string(from: entries[0].modified)))
            #expect(!browser.dateClockIsRunning)
            browser.setDateTimeFormat(.application)
            browser.viewDidAppear()
            #expect(browser.dateClockIsRunning)
            let baseline = probe.counts
            #expect(probe.reads > 0 && probe.loads > 0)
            let widths = browser.table.tableColumns.map(\.width)
            let before = previewDateText(gallery)
            var selectionChanges = 0
            browser.selectionChanged = { _ in selectionChanges += 1 }
            now = now.addingTimeInterval(10)
            browser.dateClockTick()
            #expect(previewDateText(gallery) != before && probe.counts == baseline)
            #expect(selectionChanges == 0 && browser.table.tableColumns.map(\.width) == widths)
            browser.select(urls: entries.map(\.url))
            #expect(!browser.dateClockIsRunning)
            browser.select(urls: [entries[1].url])
            #expect(browser.dateClockIsRunning)
            browser.select(urls: [])
            #expect(!browser.dateClockIsRunning)
            browser.select(urls: [entries[0].url])
            window.surfaceOccluded = true
            browser.dateClockTick()
            #expect(!browser.dateClockIsRunning)
            window.surfaceOccluded = false
            browser.viewDidAppear()
            #expect(browser.dateClockIsRunning)
            for format in [DateTimeFormat.system, .universal] {
                browser.setDateTimeFormat(format)
                #expect(!browser.dateClockIsRunning)
            }
            browser.setDateTimeFormat(.application)
            browser.suspendFolderSurface()
            #expect(!browser.dateClockIsRunning)
        }
    }
}
