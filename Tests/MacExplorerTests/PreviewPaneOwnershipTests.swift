import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func previewOwnershipLabels(_ view: NSView) -> [String] {
    view.subviews.flatMap { child -> [String] in
        if let field = child as? NSTextField, !field.isHidden { return [field.stringValue] }
        return previewOwnershipLabels(child)
    }
}

private func previewOwnershipEntry(_ name: String, kind: String, root: URL) -> FileEntry {
    let url = root.appendingPathComponent(name)
    return FileEntry(url: url, id: url.path, name: name, isDirectory: false, isPackage: false,
        isSymbolicLink: false, isPlaceholder: false, size: 128,
        modified: Date(timeIntervalSince1970: 981_173_106), created: Date(timeIntervalSince1970: 946_800_000),
        kind: kind, typeIdentifier: "public.data", tags: [])
}

extension AppKitWindowTests {
@Suite @MainActor
struct PreviewPaneOwnershipTests {
    @Test func activationProjectsCachedCommandSelectionWithoutReselecting() async throws {
        // Independent setups keep a stale first transition from masking the reverse direction.
        for initiallyCompanion in [false, true] {
            try await withDetailsWidthFixture { fixture in
                fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
                let empty: DirectoryReadOperation = { _, _, receive in
                    await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
                }
                let owner = fixture.window(saved: nil,
                    commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }) }, readDirectory: empty)
                owner.filePreview.availability = { _ in .local }
                owner.filePreview.makeContent = { _, container in
                    let view = NSView()
                    container.addSubview(view)
                    return QuickLookPreviewContent(view: view, close: {})
                }
                defer {
                    owner.filePreview.closePresentation()
                    owner.filePreview.clearPreview()
                }
                owner.browser.setAutomaticallyFitsDetailsColumns(false)
                owner.navigate(fixture.root)
                await owner.listingTask?.value
                await owner.gitTask?.value
                owner.openCompanion(.folder(fixture.root), readDirectory: empty)
                let companion = try #require(owner.companion)
                companion.address.readFolders = { _, _ in [] }
                companion.browser.setAutomaticallyFitsDetailsColumns(false)
                await companion.task?.value
                await companion.gitTask?.value

                let primary = previewOwnershipEntry("Primary cached.txt", kind: "Primary cached kind", root: fixture.root)
                let secondary = previewOwnershipEntry("Companion cached.txt", kind: "Companion cached kind", root: fixture.root)
                owner.browser.display([primary], directory: fixture.root)
                companion.browser.display([secondary], directory: fixture.root)
                owner.browser.select(urls: [primary.url])
                companion.browser.select(urls: [secondary.url])
                let search = try #require(owner.search.searchField as? PaneSearchField)
                try #require(search.activate != nil)
                try #require(companion.activate != nil)
                if initiallyCompanion { companion.activate?() } else { search.activate?() }

                fixture.defaults.set(true, forKey: "showPreviewPane")
                owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
                let previewItem = try #require(owner.splits.splitViewItems.first { $0.viewController === owner.filePreview })
                try #require(!previewItem.isCollapsed)
                let initial = initiallyCompanion ? secondary : primary
                try #require(owner.commandSelection == [initial])
                try #require(owner.inspector.entries == [initial])
                let initialLabels = previewOwnershipLabels(owner.filePreview.view)
                try #require(initialLabels.contains(initial.name))
                try #require(initialLabels.contains { $0.contains("Kind: \(initial.kind)") && $0.contains("Location: \(initial.url.path)") })

                let primaryHistory = owner.history
                let companionHistory = companion.history
                let primaryDirectory = try #require(owner.browser.acceptedColumnFolder)
                let companionDirectory = try #require(companion.browser.acceptedColumnFolder)
                let primaryIdentity = owner.navigationIdentity
                let companionIdentity = companion.navigationIdentity
                try #require(primaryHistory.location == .folder(fixture.root.standardizedFileURL))
                try #require(companionHistory.location == .folder(fixture.root.standardizedFileURL))
                try #require(primaryDirectory == fixture.root.standardizedFileURL)
                try #require(companionDirectory == fixture.root.standardizedFileURL)
                try #require(owner.browser.selected == [primary] && companion.browser.selected == [secondary])

                // Only activation changes after the baseline; no selection callback is redelivered.
                if initiallyCompanion {
                    (owner.search.searchField as? PaneSearchField)?.activate?()
                } else {
                    companion.activate?()
                }

                let expected = initiallyCompanion ? primary : secondary
                let expectedBrowser = initiallyCompanion ? owner.browser : companion.browser
                #expect(owner.secondaryIsActive == !initiallyCompanion)
                #expect(owner.commandBrowser === expectedBrowser)
                #expect(owner.commandSelection == [expected])
                #expect(owner.inspector.entries == [expected])
                #expect(!previewItem.isCollapsed)
                let labels = previewOwnershipLabels(owner.filePreview.view)
                #expect(labels.contains(expected.name))
                #expect(labels.contains { $0.contains("Kind: \(expected.kind)") && $0.contains("Location: \(expected.url.path)") })
                #expect(!labels.contains(initial.name))
                #expect(owner.browser.selected == [primary])
                #expect(companion.browser.selected == [secondary])
                #expect(owner.history == primaryHistory)
                #expect(companion.history == companionHistory)
                #expect(owner.commandRoute == .folder(fixture.root.standardizedFileURL))
                #expect(owner.browser.acceptedColumnFolder == primaryDirectory)
                #expect(companion.browser.acceptedColumnFolder == companionDirectory)
                #expect(owner.navigationIdentity == primaryIdentity)
                #expect(companion.navigationIdentity == companionIdentity)
            }
        }
    }
}
}

@MainActor
private final class PreviewOwnershipProbe {
    var availabilityByURL: [URL: QuickLookPreviewContent.Availability] = [:]
    var reads: [URL] = []
    var loads: [URL] = []
    var closes: [Int] = []
    var counts: [Int] { [reads.count, loads.count, closes.count] }

    func install(_ pane: FilePreviewPane) {
        pane.availability = { [self] url in
            reads.append(url)
            return availabilityByURL[url] ?? .local
        }
        pane.makeContent = { [self] url, container in
            loads.append(url)
            let session = loads.count
            let view = NSView()
            container.addSubview(view)
            return QuickLookPreviewContent(view: view) { [self] in closes.append(session) }
        }
    }
}

@MainActor
private final class PreviewOwnershipResponderWindow: NSWindow {
    var responderForSelection: NSResponder?
    override var firstResponder: NSResponder? { responderForSelection }
}

@MainActor
private func previewOwnershipConsent(_ view: NSView) -> NSButton? {
    for child in view.subviews {
        if let button = child as? NSButton, button.title == "Download and Preview" { return button }
        if let button = previewOwnershipConsent(child) { return button }
    }
    return nil
}

@MainActor
private func withPreviewOwnershipFixture(
    _ body: @MainActor (DetailsWidthFixture, ExplorerWindow, CompanionPane, PreviewOwnershipProbe) throws -> Void
) async throws {
    try await withDetailsWidthFixture { fixture in
        fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        let empty: DirectoryReadOperation = { _, _, receive in
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        let owner = fixture.window(saved: nil,
            commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }) }, readDirectory: empty)
        let probe = PreviewOwnershipProbe()
        probe.install(owner.filePreview)
        defer {
            owner.filePreview.closePresentation()
            owner.filePreview.clearPreview()
        }
        owner.browser.setAutomaticallyFitsDetailsColumns(false)
        owner.navigate(fixture.root)
        await owner.listingTask?.value
        await owner.gitTask?.value
        owner.openCompanion(.folder(fixture.root), readDirectory: empty)
        let companion = try #require(owner.companion)
        companion.address.readFolders = { _, _ in [] }
        companion.browser.setAutomaticallyFitsDetailsColumns(false)
        await companion.task?.value
        await companion.gitTask?.value
        let search = try #require(owner.search.searchField as? PaneSearchField)
        try #require(search.activate != nil && companion.activate != nil)
        search.activate?()
        try #require(owner.browser.acceptedColumnFolder == fixture.root.standardizedFileURL)
        try #require(companion.browser.acceptedColumnFolder == fixture.root.standardizedFileURL)
        // The shared fixture retains, cancels and drains owner tasks before restoring globals.
        try body(fixture, owner, companion, probe)
    }
}

extension AppKitWindowTests.PreviewPaneOwnershipTests {
    @Test func selectionDrivenActivationCreatesOnePreviewInEachDirection() async throws {
        for initiallyCompanion in [false, true] {
            try await withPreviewOwnershipFixture { fixture, owner, companion, probe in
                let primary = previewOwnershipEntry("Primary.txt", kind: "Primary kind", root: fixture.root)
                let secondary = previewOwnershipEntry("Companion.txt", kind: "Companion kind", root: fixture.root)
                owner.browser.display([primary], directory: fixture.root)
                companion.browser.display([secondary], directory: fixture.root)
                owner.browser.select(urls: [primary.url])
                companion.browser.select(urls: [secondary.url])
                let search = try #require(owner.search.searchField as? PaneSearchField)
                if initiallyCompanion { companion.activate?() } else { search.activate?() }

                let originalWindow = try #require(owner.window)
                let shell = try #require(originalWindow.contentViewController)
                let window = PreviewOwnershipResponderWindow(contentRect: originalWindow.contentLayoutRect,
                    styleMask: [.borderless], backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                originalWindow.contentViewController = nil
                window.contentViewController = shell
                owner.window = window
                defer {
                    owner.filePreview.clearPreview()
                    window.contentViewController = nil
                    window.contentView = nil
                    owner.window = originalWindow
                    originalWindow.contentViewController = shell
                    window.delegate = nil
                    window.close()
                    owner.filePreview.clearPreview()
                }
                let target = initiallyCompanion ? owner.browser : companion.browser
                window.responderForSelection = target.table
                try #require(target.view.window === window)
                fixture.defaults.set(true, forKey: "showPreviewPane")
                owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
                let initial = initiallyCompanion ? secondary : primary
                try #require(probe.loads.last == initial.url)
                let baseline = probe.counts
                let histories = [owner.history, companion.history]
                let directories = [owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder]
                let expected = initiallyCompanion ? primary : secondary

                target.select(urls: [expected.url])

                #expect(owner.secondaryIsActive == !initiallyCompanion)
                #expect(owner.commandSelection == [expected] && owner.inspector.entries == [expected])
                #expect(previewOwnershipLabels(owner.filePreview.view).contains(expected.name))
                #expect(probe.counts == baseline.map { $0 + 1 })
                #expect(probe.reads.last == expected.url && probe.loads.last == expected.url)
                #expect([owner.browser.selected, companion.browser.selected] == [[primary], [secondary]])
                #expect([owner.history, companion.history] == histories)
                #expect([owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder] == directories)
            }
        }
    }

    @Test func repeatedActivationIsIdleAndCollapsedChangesWaitForExpansion() async throws {
        try await withPreviewOwnershipFixture { fixture, owner, companion, probe in
            let search = try #require(owner.search.searchField as? PaneSearchField)
            let primary = previewOwnershipEntry("Primary.txt", kind: "Primary kind", root: fixture.root)
            let secondary = previewOwnershipEntry("Companion.txt", kind: "Companion kind", root: fixture.root)
            owner.browser.display([primary], directory: fixture.root)
            companion.browser.display([secondary], directory: fixture.root)
            owner.browser.select(urls: [primary.url])
            companion.browser.select(urls: [secondary.url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            try #require(probe.loads.last == primary.url)
            let primarySession = probe.loads.count
            let histories = [owner.history, companion.history]
            let directories = [owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder]
            let primaryBaseline = probe.counts
            search.activate?()
            search.activate?()
            #expect(probe.counts == primaryBaseline)

            fixture.defaults.set(false, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            #expect(probe.closes.filter { $0 == primarySession }.count == 1)
            let collapsedBaseline = probe.counts
            companion.activate?()
            #expect(owner.commandSelection == [secondary] && owner.inspector.entries == [secondary])
            #expect(probe.counts == collapsedBaseline)

            fixture.defaults.set(true, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            #expect(previewOwnershipLabels(owner.filePreview.view).contains(secondary.name))
            #expect(probe.loads.last == secondary.url)
            let expandedBaseline = probe.counts
            companion.activate?()
            companion.activate?()
            #expect(probe.counts == expandedBaseline)
            owner.filePreview.clearPreview()
            #expect(probe.closes.count == probe.loads.count)
            #expect(Set(probe.closes).count == probe.closes.count)
            #expect([owner.browser.selected, companion.browser.selected] == [[primary], [secondary]])
            #expect([owner.history, companion.history] == histories)
            #expect([owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder] == directories)
        }
    }

    @Test func emptyAndMultipleOwnerSelectionsClearSinglePreviewAndReleaseItsSession() async throws {
        for selectionCount in [0, 2] {
            try await withPreviewOwnershipFixture { fixture, owner, companion, probe in
                let search = try #require(owner.search.searchField as? PaneSearchField)
                let primary = previewOwnershipEntry("Primary.txt", kind: "Primary kind", root: fixture.root)
                let secondary = [
                    previewOwnershipEntry("Companion one.txt", kind: "First kind", root: fixture.root),
                    previewOwnershipEntry("Companion two.txt", kind: "Second kind", root: fixture.root)
                ]
                let selected = Array(secondary.prefix(selectionCount))
                owner.browser.display([primary], directory: fixture.root)
                companion.browser.display(secondary, directory: fixture.root)
                owner.browser.select(urls: [primary.url])
                companion.browser.select(urls: selected.map(\.url))
                fixture.defaults.set(true, forKey: "showPreviewPane")
                owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
                try #require(probe.loads.last == primary.url)
                let histories = [owner.history, companion.history]
                let directories = [owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder]
                let baseline = probe.counts
                let primarySession = probe.loads.count

                companion.activate?()

                #expect(owner.commandSelection == selected && owner.inspector.entries == selected)
                let labels = previewOwnershipLabels(owner.filePreview.view)
                #expect(labels.contains(selectionCount == 0 ? "Select a file to preview" : "2 items selected"))
                #expect(!labels.contains(primary.name))
                #expect(!labels.contains { $0.contains("Kind:") || $0.contains("Location:") })
                #expect(probe.counts == [baseline[0], baseline[1], baseline[2] + 1])
                #expect(probe.closes.last == primarySession)

                search.activate?()

                #expect(previewOwnershipLabels(owner.filePreview.view).contains(primary.name))
                #expect(probe.reads.last == primary.url && probe.loads.last == primary.url)
                #expect(probe.counts == [baseline[0] + 1, baseline[1] + 1, baseline[2] + 1])
                #expect([owner.browser.selected, companion.browser.selected] == [[primary], selected])
                #expect([owner.history, companion.history] == histories)
                #expect([owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder] == directories)
            }
        }
    }

    @Test func ownerSwitchRevokesCloudConsentAndRepeatsFreshAvailabilityCheck() async throws {
        try await withPreviewOwnershipFixture { fixture, owner, companion, probe in
            let search = try #require(owner.search.searchField as? PaneSearchField)
            let primary = previewOwnershipEntry("Primary.txt", kind: "Primary kind", root: fixture.root)
            let secondary = previewOwnershipEntry("Cloud companion.txt", kind: "Cloud kind", root: fixture.root)
            probe.availabilityByURL[secondary.url] = .downloadRequired
            owner.browser.display([primary], directory: fixture.root)
            companion.browser.display([secondary], directory: fixture.root)
            owner.browser.select(urls: [primary.url])
            companion.browser.select(urls: [secondary.url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            try #require(probe.loads.last == primary.url)
            let histories = [owner.history, companion.history]
            let directories = [owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder]
            let baseline = probe.counts

            companion.activate?()

            let consent = try #require(previewOwnershipConsent(owner.filePreview.view))
            try #require(!consent.isHidden)
            #expect(probe.reads.last == secondary.url)
            #expect(probe.counts == [baseline[0] + 1, baseline[1], baseline[2] + 1])
            let action = try #require(consent.action)
            try #require(NSApp.sendAction(action, to: consent.target, from: consent))
            try #require(consent.isHidden && probe.loads.last == secondary.url)
            #expect(probe.counts == [baseline[0] + 2, baseline[1] + 1, baseline[2] + 1])
            let grantedSession = probe.loads.count
            let granted = probe.counts

            search.activate?()

            #expect(consent.isHidden)
            #expect(probe.reads.last == primary.url && probe.loads.last == primary.url)
            #expect(probe.counts == [granted[0] + 1, granted[1] + 1, granted[2] + 1])
            #expect(probe.closes.last == grantedSession)
            let returned = probe.counts
            let primarySession = probe.loads.count

            companion.activate?()

            #expect(!consent.isHidden)
            #expect(previewOwnershipLabels(owner.filePreview.view).contains(secondary.name))
            #expect(probe.reads.last == secondary.url)
            #expect(probe.counts == [returned[0] + 1, returned[1], returned[2] + 1])
            #expect(probe.closes.last == primarySession)
            #expect(Set(probe.closes).count == probe.closes.count)
            #expect(owner.commandSelection == [secondary] && owner.inspector.entries == [secondary])
            #expect([owner.browser.selected, companion.browser.selected] == [[primary], [secondary]])
            #expect([owner.history, companion.history] == histories)
            #expect([owner.browser.acceptedColumnFolder, companion.browser.acceptedColumnFolder] == directories)
        }
    }
}
