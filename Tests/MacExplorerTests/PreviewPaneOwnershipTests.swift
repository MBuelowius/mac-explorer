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
