import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

extension AppKitWindowTests {
@Suite @MainActor
struct PreviewTagActivationTests {
    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    // Files' pinned MIT InfoPane.xaml:373-423 and InfoPane.xaml.cs:92-100
    // expose cached tags as find actions. The native route must retain its folder owner.
    @Test(arguments: [(false, 0), (false, 1), (true, 0), (true, 1)], FileBrowser.ViewMode.allCases)
    func cachedPreviewTagFindsExactTagInOriginatingFolder(
        _ originAndTag: (Bool, Int), mode: FileBrowser.ViewMode
    ) async throws {
        let tags = [FileTag("Team Work", color: 4), FileTag("A \"quoted\" \\ tag", color: 6)]
        let (companionIsOwner, tagIndex) = originAndTag
        let tag = tags[tagIndex]
        try await withDetailsWidthFixture { fixture in
            fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            let empty: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let controller = fixture.window(saved: nil,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                readDirectory: empty, gitReader: { _ in nil })
            let makeContent: (URL, NSView) -> QuickLookPreviewContent? = { _, container in
                let view = NSView()
                container.addSubview(view)
                return QuickLookPreviewContent(view: view, close: {})
            }
            controller.filePreview.availability = { _ in .local }
            controller.filePreview.makeContent = makeContent
            defer {
                controller.filePreview.closePresentation()
                controller.filePreview.clearPreview()
                fixture.track(controller.scopedTagSearch)
                if let pane = controller.companion { fixture.track(pane.scopedTagSearch) }
            }

            let primaryFolder = try fixture.folder("Primary")
            let companionFolder = try fixture.folder("Companion")
            controller.browser.setAutomaticallyFitsDetailsColumns(false)
            controller.navigate(primaryFolder)
            await controller.listingTask?.value
            await controller.gitTask?.value
            controller.openCompanion(.folder(companionFolder), readDirectory: empty)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            pane.browser.setAutomaticallyFitsDetailsColumns(false)
            await pane.task?.value
            await pane.gitTask?.value

            // Gallery is a separate preview consumer; replace its backend before selection.
            var galleries: [FileGalleryPreview] = []
            for browser in [controller.browser, pane.browser] {
                browser.viewMode = mode
                if mode == .gallery {
                    let gallery = try #require(descendants(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
                    gallery.availability = { _ in .local }
                    gallery.makeContent = makeContent
                    gallery.iconForFile = { _ in nil }
                    galleries.append(gallery)
                }
            }
            defer { for gallery in galleries { gallery.clearPreview() } }

            // No backing file, metadata, tag write, or content is needed for cached selection.
            let entries = [primaryFolder, companionFolder].enumerated().map { index, folder in
                let name = index == 0 ? "Primary cached.txt" : "Companion cached.txt"
                let url = folder.appendingPathComponent(name)
                return FileEntry(url: url, id: url.path, name: name, isDirectory: false, isPackage: false,
                    isSymbolicLink: false, isPlaceholder: false, size: 128,
                    modified: Date(timeIntervalSince1970: 981_173_106),
                    created: Date(timeIntervalSince1970: 946_800_000),
                    kind: "Cached test file", typeIdentifier: "public.data", tags: tags)
            }
            controller.browser.display([entries[0]], directory: primaryFolder)
            pane.browser.display([entries[1]], directory: companionFolder)
            controller.browser.select(urls: [entries[0].url])
            pane.browser.select(urls: [entries[1].url])
            let primaryActivation = try #require(controller.search.searchField as? PaneSearchField)
            try #require(primaryActivation.activate != nil && pane.activate != nil)
            // Exercise both activation directions with the real installed owner callbacks.
            if companionIsOwner {
                primaryActivation.activate?()
                pane.activate?()
            } else {
                pane.activate?()
                primaryActivation.activate?()
            }
            let browser = companionIsOwner ? pane.browser : controller.browser
            let otherBrowser = companionIsOwner ? controller.browser : pane.browser
            let entry = entries[companionIsOwner ? 1 : 0]
            let folder = (companionIsOwner ? companionFolder : primaryFolder).standardizedFileURL
            // Deliver selection through the browser's real callback, including columns/gallery.
            browser.select(urls: [entry.url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            controller.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            let previewItem = try #require(controller.splits.splitViewItems.first { $0.viewController === controller.filePreview })
            try #require(!previewItem.isCollapsed)
            try #require(controller.commandBrowser === browser)
            try #require(controller.commandSelection == [entry])
            try #require(controller.inspector.entries == [entry])
            try #require(browser.acceptedColumnFolder == folder)
            try #require(controller.commandRoute == .folder(folder))
            try #require(browser.viewMode == mode && browser.selected == [entry])
            try #require(otherBrowser.viewMode == mode)
            try #require(otherBrowser.selected == [entries[companionIsOwner ? 0 : 1]])
            try #require(controller.browser.acceptedColumnFolder == primaryFolder.standardizedFileURL)
            try #require(pane.browser.acceptedColumnFolder == companionFolder.standardizedFileURL)
            try #require(entry.tags == tags)
            let labels = descendants(controller.filePreview.view).compactMap { $0 as? NSTextField }
                .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
            try #require(labels.contains(entry.name))
            try #require(labels.contains { $0.contains("Kind: \(entry.kind)") && $0.contains("Location: \(entry.url.path)") })

            let otherHistory = companionIsOwner ? controller.history : pane.history
            let otherOptions = companionIsOwner ? controller.options : pane.options
            let otherSelection = otherBrowser.selected
            let ownerHistory = companionIsOwner ? pane.history : controller.history
            let ownerOptions = companionIsOwner ? pane.options : controller.options
            let otherSearch = companionIsOwner ? controller.scopedTagSearch : pane.scopedTagSearch
            var pickerCalls = 0
            controller.scopedTagDirectoryPicker = { _, _ in pickerCalls += 1 }
            for search in [controller.scopedTagSearch, pane.scopedTagSearch] {
                search.finderDispatch = { _ in Issue.record("Preview tag find must not dispatch to Finder") }
            }

            // This is the intended baseline failure: real Preview has text, but no tag button.
            let button = try #require(descendants(controller.filePreview.view).compactMap { $0 as? NSButton }.first {
                let label = $0.accessibilityLabel() ?? ""
                return label.contains(tag.name) && label.localizedCaseInsensitiveContains("find")
            }, "Preview must expose a native Find button for cached tag \(tag.name)")
            try #require(!button.isHiddenOrHasHiddenAncestor && button.isEnabled)
            #expect(button.accessibilityRole() == .button)
            #expect(button.acceptsFirstResponder)
            #expect(button.toolTip?.contains(tag.name) == true)
            #expect(button.toolTip?.localizedCaseInsensitiveContains("find") == true)
            let action = try #require(button.action)
            try #require(button.target != nil)
            #expect(button.sendAction(action, to: button.target))

            let search = companionIsOwner ? pane.scopedTagSearch : controller.scopedTagSearch
            fixture.track(search)
            let queryOwner = search.queryOwner
            let query = search.queryTask
            let delivery = search.deliveryTask
            let metadataWork = queryOwner?.pendingMetadataWork
            let scope = try ScopedTagLocation(tag: tag.name, roots: [folder])
            #expect((companionIsOwner ? pane.route : controller.history.location) == .scopedTag(scope))
            #expect(search.state.request?.tag == tag.name)
            #expect(search.state.request?.roots == [folder])
            var expectedHistory = ownerHistory
            expectedHistory.visit(.scopedTag(scope))
            #expect((companionIsOwner ? pane.history : controller.history) == expectedHistory)
            #expect((companionIsOwner ? pane.options : controller.options) == ownerOptions)
            #expect(pickerCalls == 0)
            #expect(controller.secondaryIsActive == companionIsOwner)
            #expect((companionIsOwner ? controller.history : pane.history) == otherHistory)
            #expect((companionIsOwner ? controller.options : pane.options) == otherOptions)
            #expect(otherBrowser.selected == otherSelection)
            #expect(otherSearch.state.request == nil && otherSearch.queryTask == nil)
            #expect(controller.options.query.isEmpty && pane.options.query.isEmpty)
            #expect(controller.options.tag == nil && pane.options.tag == nil)

            // Retain every fake query task across stop(), which clears the controller handles.
            search.stop()
            queryOwner?.cancel()
            query?.cancel()
            delivery?.cancel()
            metadataWork?.cancel()
            _ = await query?.result
            await delivery?.value
            await metadataWork?.value
        }
    }
}

extension AppKitWindowTests.PreviewTagActivationTests {
    @Test(arguments: [false, true], [false, true])
    func reparentedTagContainerCannotNavigateOriginalOwner(_ secondary: Bool, _ accessibility: Bool) async throws {
        try await withPreviewTagOwner(secondary) { c in
            let preview = c.controller.filePreview.view
            let originalWindow = try #require(preview.window)
            let tags = try #require(descendants(preview).compactMap { $0 as? PreviewTagsView }.first)
            let button = try #require(tags.subviews.compactMap { $0 as? NSButton }.first)
            try #require(button.isEnabled && button.window === originalWindow)
            let action = try #require(button.action)
            let borrowedWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
                styleMask: .borderless, backing: .buffered, defer: false)
            borrowedWindow.isReleasedWhenClosed = false
            defer {
                tags.removeFromSuperview()
                borrowedWindow.contentView = nil
                borrowedWindow.close()
            }
            let borrowedContent = try #require(borrowedWindow.contentView)
            tags.removeFromSuperview()
            borrowedContent.addSubview(tags)
            try #require(button.window === borrowedWindow && tags.window === borrowedWindow)
            try #require(!tags.isDescendant(of: preview) && !button.isHiddenOrHasHiddenAncestor)
            try #require(preview.window === originalWindow && c.controller.commandSelection == [c.entry])
            let routes = [c.controller.history.location, c.pane.route]
            if accessibility { _ = button.accessibilityPerformPress() }
            else { #expect(button.sendAction(action, to: button.target)) }
            #expect([c.controller.history.location, c.pane.route] == routes)
            #expect(c.controller.scopedTagSearch.state.request == nil)
            #expect(c.pane.scopedTagSearch.state.request == nil)
        }
    }
}
}

@MainActor
private final class PreviewTagReadProbe {
    var availability = 0
    var content = 0
    var closed = 0
    var counts: [Int] { [availability, content, closed] }
}

@MainActor
private struct PreviewTagOwnerContext {
    let fixture: DetailsWidthFixture
    let controller: ExplorerWindow
    let pane: CompanionPane
    let entry: FileEntry
    let listing: ControlledWidthListing
    let probe: PreviewTagReadProbe
    let secondary: Bool
    var browser: FileBrowser { secondary ? pane.browser : controller.browser }
    var search: ScopedTagSearchController { secondary ? pane.scopedTagSearch : controller.scopedTagSearch }
    var route: NavigationHistory.Location { secondary ? pane.route : controller.history.location }
}

extension AppKitWindowTests.PreviewTagActivationTests {
    private func withPreviewTagOwner(
        _ secondary: Bool, placeholder: Bool = false,
        tags: [FileTag] = [FileTag("Exact \"name\" \\ tag", color: 4)],
        _ body: @MainActor (PreviewTagOwnerContext) async throws -> Void
    ) async throws {
        try await withDetailsWidthFixture { fixture in
            fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            let folders = try [fixture.folder("Primary"), fixture.folder("Companion")]
            let entries = folders.enumerated().map { index, folder in
                let url = folder.appendingPathComponent("Cached\(index).txt")
                return FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                    isDirectory: false, isPackage: false, isSymbolicLink: false,
                    isPlaceholder: placeholder, size: 128, modified: .distantPast, created: .distantPast,
                    kind: "Cached test file", typeIdentifier: "public.data", tags: tags)
            }
            let primary = fixture.listing(), companion = fixture.listing()
            let controller = fixture.window(listing: primary,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                gitReader: { _ in nil })
            let probe = PreviewTagReadProbe()
            controller.filePreview.availability = { _ in probe.availability += 1; return .local }
            controller.filePreview.makeContent = { _, container in
                probe.content += 1
                let view = NSView()
                container.addSubview(view)
                return QuickLookPreviewContent(view: view) { probe.closed += 1 }
            }
            defer {
                fixture.track(controller.scopedTagSearch)
                if let pane = controller.companion { fixture.track(pane.scopedTagSearch) }
                controller.filePreview.closePresentation()
                controller.filePreview.clearPreview()
            }
            controller.scopedTagDirectoryPicker = { _, _ in Issue.record("Preview tag must not open a picker") }
            controller.browser.setAutomaticallyFitsDetailsColumns(false)
            controller.navigate(folders[0])
            let first = await primary.next()
            await first.deliver([entries[0]], finished: true)
            first.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            controller.openCompanion(.folder(folders[1]), readDirectory: companion.operation)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            pane.browser.setAutomaticallyFitsDetailsColumns(false)
            let second = await companion.next()
            await second.deliver([entries[1]], finished: true)
            second.finish()
            await pane.task?.value
            await pane.gitTask?.value
            for browser in [controller.browser, pane.browser] { browser.viewMode = .icons }
            for search in [controller.scopedTagSearch, pane.scopedTagSearch] {
                search.finderDispatch = { _ in Issue.record("Preview tag must not dispatch to Finder") }
            }
            controller.browser.select(urls: [entries[0].url])
            pane.browser.select(urls: [entries[1].url])
            let primaryActivation = try #require(controller.search.searchField as? PaneSearchField)
            try #require(primaryActivation.activate != nil && pane.activate != nil)
            if secondary { pane.activate?() } else { primaryActivation.activate?() }
            fixture.defaults.set(true, forKey: "showPreviewPane")
            controller.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            let entry = entries[secondary ? 1 : 0]
            try #require(controller.commandSelection == [entry])
            try #require(controller.inspector.entries == [entry])
            try #require(controller.commandRoute == .folder(folders[secondary ? 1 : 0]))
            try bodyLabels(controller, entry: entry)
            var failure: (any Error)?
            do {
                try await body(PreviewTagOwnerContext(fixture: fixture, controller: controller, pane: pane,
                    entry: entry, listing: secondary ? companion : primary, probe: probe, secondary: secondary))
            } catch { failure = error }
            let searches = [controller.scopedTagSearch, pane.scopedTagSearch]
            let queries = searches.compactMap(\.queryTask)
            let deliveries = searches.compactMap(\.deliveryTask)
            let owners = searches.compactMap(\.queryOwner)
            let metadata = owners.compactMap(\.pendingMetadataWork)
            for search in searches { fixture.track(search); search.stop() }
            for owner in owners { owner.cancel() }
            for task in queries { task.cancel() }
            for task in deliveries + metadata { task.cancel() }
            for task in queries { _ = await task.result }
            for task in deliveries + metadata { await task.value }
            if let failure { throw failure }
        }
    }

    private func bodyLabels(_ controller: ExplorerWindow, entry: FileEntry) throws {
        let labels = descendants(controller.filePreview.view).compactMap { $0 as? NSTextField }
            .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
        try #require(labels.contains(entry.name))
        try #require(labels.contains { $0.contains("Kind: \(entry.kind)") && $0.contains(entry.url.path) })
    }

    @Test(arguments: [false, true], ["pane", "selection", "entry", "pending", "clear", "collapse", "close", "detach", "hidden", "home", "stopped"])
    func retainedPreviewActionsCannotCrossOwnerBoundaries(_ secondary: Bool, _ invalidation: String) async throws {
        try await withPreviewTagOwner(secondary) { c in
            let button = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel()?.contains(c.entry.tags[0].name) == true })
            try #require(button.isEnabled)
            let action = try #require(button.action)
            switch invalidation {
            case "pane":
                if secondary { (c.controller.search.searchField as? PaneSearchField)?.activate?() }
                else { c.pane.activate?() }
            case "selection": c.browser.select(urls: [])
            case "entry": c.browser.entries = [c.entry]
            case "pending":
                let destination = c.fixture.root.appendingPathComponent("Pending")
                if secondary { c.pane.navigate(destination) } else { c.controller.navigate(destination) }
                let request = await c.listing.next()
                #expect(button.sendAction(action, to: button.target))
                #expect(c.search.state.request == nil)
                request.finish(CancellationError())
                await (secondary ? c.pane.task : c.controller.listingTask)?.value
            case "clear":
                c.controller.filePreview.clearPreview()
                c.browser.rebindVisibleDetailsTagActions()
                c.controller.filePreview.refreshTagActivation()
            case "collapse":
                c.fixture.defaults.set(false, forKey: "showPreviewPane")
                c.controller.applyPresentationSettings(ExplorerSettingsValues(defaults: c.fixture.defaults), changedKey: "showPreviewPane")
            case "close":
                c.controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                c.controller.filePreview.refreshTagActivation()
            case "detach": button.removeFromSuperview()
            case "hidden": button.isHidden = true
            case "home":
                if secondary { c.pane.navigate(.home) } else { c.controller.showHome() }
            case "stopped":
                if secondary { c.pane.stop() } else { c.browser.suspendFolderSurface() }
            default: Issue.record("Unknown owner invalidation")
            }
            let routes = [c.controller.history.location, c.pane.route]
            if invalidation == "clear" || invalidation == "close" {
                #expect(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                    .allSatisfy { $0.accessibilityLabel()?.contains(c.entry.tags[0].name) != true })
            }
            #expect(button.sendAction(action, to: button.target))
            _ = button.accessibilityPerformPress()
            #expect([c.controller.history.location, c.pane.route] == routes)
            #expect(c.controller.scopedTagSearch.state.request == nil)
            #expect(c.pane.scopedTagSearch.state.request == nil)
        }
    }

    @Test(arguments: [false, true], [(false, false), (false, true), (true, false), (true, true)])
    func refreshAndCancelledNavigationRenewOnlyTagBindings(_ secondary: Bool, _ recoveryAndCloud: (Bool, Bool)) async throws {
        let (recover, placeholder) = recoveryAndCloud
        try await withPreviewTagOwner(secondary, placeholder: placeholder) { c in
            let tag = c.entry.tags[0]
            let old = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel()?.contains(tag.name) == true })
            let consent = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                .first { $0.title == "Download and Preview" })
            if placeholder {
                try #require(!consent.isHidden)
                #expect(c.probe.counts == [0, 0, 0])
            }
            let counts = c.probe.counts
            let clock = c.controller.filePreview.dateClockGeneration
            var selections = 0
            let selectionChanged = c.browser.selectionChanged
            c.browser.selectionChanged = { entries in selections += 1; selectionChanged?(entries) }
            let folder = c.entry.url.deletingLastPathComponent()
            if recover {
                let pending = c.fixture.root.appendingPathComponent("Pending")
                if secondary { c.pane.navigate(pending) } else { c.controller.navigate(pending) }
            } else {
                if secondary { c.pane.refresh() } else { c.controller.refresh(nil) }
            }
            let task = secondary ? c.pane.task : c.controller.listingTask
            let request = await c.listing.next()
            let oldAction = try #require(old.action)
            #expect(old.sendAction(oldAction, to: old.target))
            #expect(c.search.state.request == nil)
            if recover {
                task?.cancel()
                request.finish(CancellationError())
            } else {
                await request.deliver([c.entry], finished: true)
                request.finish()
            }
            await task?.value
            let fresh = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel()?.contains(tag.name) == true })
            try #require(fresh !== old && fresh.isEnabled)
            #expect(selections == 0)
            #expect(c.probe.counts == counts)
            #expect(c.controller.filePreview.dateClockGeneration == clock)
            #expect(consent.isHidden == !placeholder)
            #expect(c.route == .folder(folder))
            #expect(old.sendAction(oldAction, to: old.target))
            #expect(c.search.state.request == nil)
            if placeholder {
                let consentAction = try #require(consent.action)
                #expect(consent.sendAction(consentAction, to: consent.target))
                #expect(c.probe.counts == [1, 1, 0])
                let granted = c.probe.counts
                c.controller.filePreview.refreshTagActivation()
                #expect(c.probe.counts == granted && consent.isHidden)
            }
            let current = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel()?.contains(tag.name) == true })
            #expect(current.accessibilityPerformPress())
            #expect(c.route == .scopedTag(try ScopedTagLocation(tag: tag.name, roots: [folder])))
            #expect(c.search.state.request?.tag == tag.name)
            #expect(c.search.state.request?.roots == [folder])
            c.fixture.track(c.search)
        }
    }

    @Test(arguments: [false, true])
    func selectedCaptureRequiresExactCachedTagMembership(_ secondary: Bool) async throws {
        try await withPreviewTagOwner(secondary) { c in
            let activate = try #require(c.browser.captureSelectedTagActivation(for: c.entry))
            let tag = c.entry.tags[0]
            activate(FileTag(tag.name, color: tag.color + 1))
            activate(FileTag(tag.name + " ", color: tag.color))
            activate(FileTag("Uncached", color: tag.color))
            #expect(c.search.state.request == nil)
            let button = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? NSButton }
                .first { $0.accessibilityLabel()?.contains(tag.name) == true })
            #expect(button.accessibilityPerformPress())
            #expect(c.search.state.request?.tag == tag.name)
            #expect(c.search.state.request?.roots == [c.entry.url.deletingLastPathComponent()])
            c.fixture.track(c.search)
        }
    }

    @Test(arguments: [false, true])
    func cachedPaletteWrappingDatesAndEmptySelectionsNeedNoReads(_ secondary: Bool) async throws {
        let tags = (0...7).map { FileTag("Color \($0)", color: $0) }
            + [FileTag(String(repeating: "Long quoted \"tag\" \\ ", count: 20), color: 6)]
        try await withPreviewTagOwner(secondary, tags: tags) { c in
            let tagsView = try #require(descendants(c.controller.filePreview.view).compactMap { $0 as? PreviewTagsView }.first)
            let buttons = tagsView.subviews.compactMap { $0 as? NSButton }
            try #require(buttons.count == tags.count)
            let counts = c.probe.counts
            var narrowFrames: [NSRect] = []
            for width in [CGFloat(140), 2000, 140] {
                tagsView.setFrameSize(NSSize(width: width, height: 500))
                tagsView.layout()
                #expect(tagsView.subviews.compactMap { $0 as? NSButton }.elementsEqual(buttons, by: { $0 === $1 }))
                for (button, tag) in zip(buttons, tags) {
                    #expect(button.title == tag.name)
                    #expect(button.contentTintColor == nil)
                    #expect(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor.labelColor)
                    #expect(button.image != nil && button.accessibilityRole() == .button)
                    #expect(button.accessibilityLabel()?.contains(tag.name) == true)
                    #expect(button.toolTip?.contains(tag.name) == true)
                    #expect(button.accessibilityLabel()?.contains("indexed folder and subfolders") == true)
                    #expect(button.toolTip?.contains("indexed folder/subfolders") == true)
                    #expect(button.frame.minX >= 0 && button.frame.maxX <= width)
                    #expect(button.frame.height >= 24)
                }
                if width == 140 {
                    #expect(Set(buttons.map { $0.frame.minY }).count > 1)
                    if narrowFrames.isEmpty { narrowFrames = buttons.map(\.frame) }
                    else { #expect(buttons.map(\.frame) == narrowFrames) }
                }
                #expect(c.probe.counts == counts)
            }
            c.controller.filePreview.setDateTimeFormat(.application)
            c.controller.filePreview.setDateTimeFormat(.universal)
            #expect(tagsView.subviews.compactMap { $0 as? NSButton }.elementsEqual(buttons, by: { $0 === $1 }))
            #expect(c.probe.counts == counts)
            c.browser.select(urls: [])
            #expect(tagsView.isHidden)
            #expect(tagsView.subviews.compactMap { $0 as? NSButton }.isEmpty)
            c.controller.filePreview.refreshTagActivation()
            #expect(tagsView.isHidden)
            let folder = c.entry.url.deletingLastPathComponent()
            let url = folder.appendingPathComponent("Other cached.txt")
            let untagged = FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 0, modified: .distantPast, created: .distantPast, kind: "Cached", typeIdentifier: "public.data", tags: [])
            c.browser.display([c.entry, untagged], directory: folder)
            c.browser.select(urls: [c.entry.url, untagged.url])
            #expect(tagsView.isHidden && tagsView.subviews.compactMap { $0 as? NSButton }.isEmpty)
            c.browser.select(urls: [untagged.url])
            #expect(!tagsView.isHidden && tagsView.subviews.compactMap { $0 as? NSButton }.isEmpty)
            #expect(tagsView.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue) == ["None"])
            #expect(descendants(c.controller.filePreview.view).compactMap { $0 as? NSTextField }
                .contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.hasSuffix("\nTags:") })
        }
    }
}
