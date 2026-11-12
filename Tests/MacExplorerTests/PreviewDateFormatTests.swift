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
    var counts: [Int] { [reads, loads, closes, icons] }
    func install(_ pane: FilePreviewPane) {
        pane.availability = { [self] _ in reads += 1; return .local }
        pane.makeContent = { [self] _, container in make(in: container) }
    }
    func install(_ gallery: FileGalleryPreview) {
        gallery.availability = { [self] _ in reads += 1; return .local }
        gallery.makeContent = { [self] _, container in make(in: container) }
        gallery.iconForFile = { [self] _ in icons += 1; return nil }
    }
    private func make(in container: NSView) -> QuickLookPreviewContent {
        loads += 1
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
