import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class PreviewBoundaryFixture {
    let pane = FilePreviewPane()
    let gallery = FileGalleryPreview(frame: .zero)
    let window: NSWindow
    var fresh: QuickLookPreviewContent.Availability = .local
    var metadataFails = false
    var backendFails = false
    var reads: [URL] = []
    var loads: [URL] = []
    var closes: [Int] = []
    var iconReads = 0

    init() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500),
                          styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        pane.availability = { [unowned self] in try self.read($0) }
        gallery.availability = { [unowned self] in try self.read($0) }
        pane.makeContent = { [unowned self] in self.load($0, in: $1) }
        gallery.makeContent = { [unowned self] in self.load($0, in: $1) }
        gallery.iconForFile = { [unowned self] _ in self.iconReads += 1; return nil }
    }

    func read(_ url: URL) throws -> QuickLookPreviewContent.Availability {
        reads.append(url)
        if metadataFails { throw CocoaError(.fileReadNoPermission) }
        return fresh
    }

    func load(_ url: URL, in container: NSView) -> QuickLookPreviewContent? {
        loads.append(url)
        if backendFails { return nil }
        let number = loads.count
        let view = NSView()
        container.addSubview(view)
        return QuickLookPreviewContent(view: view) { [unowned self] in self.closes.append(number) }
    }

    func attachPane() { window.contentView = pane.view }
    func attachGallery() { window.contentView = gallery }
    func detach() {
        window.contentView = nil
        pane.viewDidDisappear()
    }
    func cleanUp() {
        // There are no asynchronous fake loads to cancel or drain.
        detach()
        pane.clearPreview()
        gallery.clearPreview()
        window.close()
    }

    var consentButton: NSButton? {
        descendants(pane.view).compactMap { $0 as? NSButton }.first { $0.title == "Download and Preview" }
    }
    func consent() throws {
        let button = try #require(consentButton)
        #expect(!button.isHidden)
        _ = NSApplication.shared.sendAction(try #require(button.action), to: button.target, from: button)
    }
    func paneSays(_ text: String) -> Bool {
        descendants(pane.view).compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue.contains(text) }
    }
    func gallerySays(_ text: String) -> Bool {
        descendants(gallery).compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue.contains(text) }
    }
    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

private func previewEntry(_ name: String = "file", placeholder: Bool = false,
                          folder: Bool = false, symlink: Bool = false, package: Bool = false) -> FileEntry {
    // Synthetic identities only: no file creation, metadata lookup, or cloud account.
    let url = URL(fileURLWithPath: "/preview-boundary-\(UUID().uuidString)/\(name)")
    return FileEntry(url: url, id: url.path, name: name, isDirectory: folder, isPackage: package,
                     isSymbolicLink: symlink, isPlaceholder: placeholder, size: 12,
                     modified: .distantPast, created: .distantPast, kind: "Test file",
                     typeIdentifier: "public.data", tags: [])
}

extension AppKitWindowTests {
@Suite @MainActor
struct PreviewReadBoundaryTests {
    @Test func conservativeCloudMapping() {
        let statuses: [URLUbiquitousItemDownloadingStatus?] = [.current, .downloaded, .notDownloaded, nil]
        for status in statuses {
            #expect(QuickLookPreviewContent.availability(isUbiquitous: true, status: status) ==
                    (status == .current ? .local : .downloadRequired))
            #expect(QuickLookPreviewContent.availability(isUbiquitous: false, status: status) == .local)
            #expect(QuickLookPreviewContent.availability(isUbiquitous: nil, status: status) == .local)
        }
    }

    @Test func paneFreshCloudRequiresConsentForCapturedURL() throws {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry()
        f.fresh = .downloadRequired
        f.attachPane(); f.pane.updateSelection([entry])
        #expect(f.reads == [entry.url]); #expect(f.loads.isEmpty)
        #expect(f.consentButton?.isHidden == false)
        try f.consent()
        #expect(f.reads == [entry.url, entry.url]); #expect(f.loads == [entry.url])
        #expect(f.consentButton?.isHidden == true)
    }

    @Test func localDispatchChecksExactlyOnceInEachComponent() {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry()
        f.attachPane(); f.pane.updateSelection([entry])
        #expect(f.reads == [entry.url]); #expect(f.loads == [entry.url])
        f.detach(); f.attachGallery(); f.gallery.display([entry])
        #expect(f.reads == [entry.url, entry.url]); #expect(f.loads == [entry.url, entry.url])
        let icons = f.iconReads
        f.gallery.display([entry])
        _ = f.gallery.fittingSize
        _ = f.pane.view.fittingSize
        #expect(f.reads.count == 2); #expect(f.loads.count == 2); #expect(f.iconReads == icons)
    }

    @Test func cachedPlaceholderStillBlocksAutomaticDispatch() throws {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry(placeholder: true)
        f.attachPane(); f.pane.updateSelection([entry])
        #expect(f.loads.isEmpty); #expect(f.consentButton?.isHidden == false)
        try f.consent()
        #expect(f.reads == [entry.url]); #expect(f.loads == [entry.url])
        f.detach(); f.attachGallery(); f.gallery.display([entry])
        #expect(f.loads == [entry.url]); #expect(f.reads == [entry.url])
    }

    @Test func metadataErrorCannotBeBypassedByConsentOrRetry() throws {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry(placeholder: true)
        f.attachPane(); f.pane.updateSelection([entry])
        f.metadataFails = true
        try f.consent()
        #expect(f.reads == [entry.url]); #expect(f.loads.isEmpty)
        #expect(f.paneSays("unavailable")); #expect(f.consentButton?.isHidden == true)
        // Even a previously delivered consent action must repeat the failing check.
        let button = try #require(f.consentButton)
        _ = NSApplication.shared.sendAction(try #require(button.action), to: button.target, from: button)
        #expect(f.reads == [entry.url, entry.url]); #expect(f.loads.isEmpty)
    }

    @Test func selectionDisappearanceAndClearRevokeConsent() throws {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry(placeholder: true)
        let other = previewEntry("other", placeholder: true)
        f.fresh = .downloadRequired
        f.attachPane(); f.pane.updateSelection([entry]); try f.consent()
        #expect(f.loads == [entry.url])
        f.pane.updateSelection([other]); #expect(f.loads.count == 1)
        f.pane.updateSelection([entry]); #expect(f.loads.count == 1)
        try f.consent(); #expect(f.loads.count == 2)
        f.pane.clearPreview(); f.pane.viewDidAppear()
        #expect(f.loads.count == 2); #expect(f.consentButton?.isHidden == false)
        try f.consent(); #expect(f.loads.count == 3)
        f.detach(); f.attachPane(); f.pane.viewDidAppear()
        #expect(f.loads.count == 3); #expect(f.consentButton?.isHidden == false)
        #expect(f.closes == [1, 2, 3])
    }

    @Test func detachedComponentsAndExistingEntryGuardsRemainIntact() {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry()
        f.pane.updateSelection([entry]); f.gallery.display([entry])
        #expect(f.reads.isEmpty); #expect(f.loads.isEmpty)
        f.pane.updateSelection([]); f.gallery.display([])
        f.attachPane()
        for item in [previewEntry(folder: true), previewEntry(symlink: true), previewEntry(folder: true, package: true)] {
            f.pane.updateSelection([item])
        }
        f.detach(); f.attachGallery()
        f.gallery.display([previewEntry(folder: true)])
        #expect(f.reads.isEmpty); #expect(f.loads.isEmpty)
        let link = previewEntry(symlink: true)
        f.gallery.display([link])
        #expect(f.reads == [link.url]); #expect(f.loads == [link.url])
    }

    @Test func galleryRetriesBlockedSameEntryAndRemainsPassive() {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry()
        f.fresh = .downloadRequired
        f.attachGallery(); f.gallery.display([entry])
        #expect(f.reads == [entry.url]); #expect(f.loads.isEmpty)
        #expect(f.gallerySays("cloud"))
        #expect(f.gallery.subviews.allSatisfy { !($0 is NSButton) })
        f.fresh = .local; f.gallery.display([entry])
        #expect(f.reads == [entry.url, entry.url]); #expect(f.loads == [entry.url])
    }

    @Test func galleryRetriesMetadataAndBackendFailuresForSameEntry() {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let entry = previewEntry()
        f.metadataFails = true
        f.attachGallery(); f.gallery.display([entry])
        #expect(f.reads == [entry.url]); #expect(f.loads.isEmpty); #expect(f.gallerySays("unavailable"))
        f.metadataFails = false; f.backendFails = true
        f.gallery.display([entry])
        #expect(f.reads.count == 2); #expect(f.loads == [entry.url]); #expect(f.gallerySays("unavailable"))
        f.backendFails = false; f.gallery.display([entry])
        #expect(f.reads.count == 3); #expect(f.loads == [entry.url, entry.url])
    }

    @Test func ownedSessionsCloseExactlyOnceOnReplacementClearAndDetach() {
        let f = PreviewBoundaryFixture(); defer { f.cleanUp() }
        let a = previewEntry(), b = previewEntry("other")
        f.attachPane(); f.pane.updateSelection([a]); f.pane.updateSelection([b])
        #expect(f.closes == [1])
        f.pane.clearPreview(); f.pane.clearPreview(); f.detach()
        #expect(f.closes == [1, 2])
        f.attachGallery(); f.gallery.display([a]); f.gallery.display([b])
        #expect(f.closes == [1, 2, 3])
        f.gallery.clearPreview(); f.gallery.clearPreview(); f.detach()
        #expect(f.closes == [1, 2, 3, 4])
        f.attachGallery(); f.gallery.display([a]); f.detach()
        #expect(f.closes == [1, 2, 3, 4, 5])
        f.attachGallery()
        #expect(f.loads.count == 6); #expect(f.reads.count == 6)
        f.detach(); #expect(f.closes == [1, 2, 3, 4, 5, 6])
    }
}
}
