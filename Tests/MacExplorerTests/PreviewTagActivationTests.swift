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
}
