import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct DetailsTagActivationTests {
    private func textFields(in view: NSView) -> [String] {
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { textFields(in: $0) }
    }

    private func prepare(_ fixture: DetailsWidthFixture, name: String) async throws
        -> (ExplorerWindow, CompanionPane, FileEntry, FileEntry, ControlledWidthListing, ControlledWidthListing) {
        let folder = try fixture.folder("Source")
        let other = try fixture.folder("Other")
        let url = folder.appendingPathComponent("Tagged.txt")
        try Data([65]).write(to: url)
        try FileTags.write([FileTag(name, color: 4)], to: url)
        let entry = try FileEntry(url: url)
        let otherURL = other.appendingPathComponent("Tagged.txt")
        try Data([66]).write(to: otherURL)
        try FileTags.write([FileTag(name, color: 4)], to: otherURL)
        let otherEntry = try FileEntry(url: otherURL)
        let primary = fixture.listing(), secondary = fixture.listing()
        // The shared fixture injects a fake candidate source and read-only metadata policy
        // before constructing either pane; no Spotlight or Git provider is used.
        let controller = fixture.window(listing: primary,
            commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
        controller.navigate(folder)
        let first = await primary.next()
        await first.deliver([entry], finished: true)
        first.finish()
        await controller.listingTask?.value
        await controller.gitTask?.value
        controller.openCompanion(.folder(other), readDirectory: secondary.operation)
        let pane = try #require(controller.companion)
        pane.address.readFolders = { _, _ in [] }
        let second = await secondary.next()
        await second.deliver([otherEntry], finished: true)
        second.finish()
        await pane.task?.value
        await pane.gitTask?.value
        for browser in [controller.browser, pane.browser] {
            browser.editDetailsColumn(.tags, visible: true)
            browser.acceptDetailsWidths(["tags": 800])
        }
        return (controller, pane, entry, otherEntry, primary, secondary)
    }

    private func cell(_ browser: FileBrowser) throws -> DetailsTagCell {
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
        browser.table.layoutSubtreeIfNeeded()
        let cell = try #require(browser.table.view(atColumn: column, row: 0, makeIfNecessary: true) as? DetailsTagCell)
        cell.layoutSubtreeIfNeeded()
        return cell
    }

    private func button(_ cell: DetailsTagCell) throws -> NSButton {
        try #require(cell.subviews.first as? NSButton)
    }

    // Calls the same target/action used by the native control, including keyboard activation.
    // This deliberately bypasses disabled appearance to exercise delivery guards.
    private func deliver(_ button: NSButton) throws {
        let action = try #require(button.action)
        #expect(button.sendAction(action, to: button.target))
    }

    @Test(arguments: [false, true], ["Team Work", " Work ", "A \"quoted\" tag", "one,two", "東京 é"])
    func exactTypedScopeBelongsToOriginalPaneWithOtherPaneActive(_ secondary: Bool, _ name: String) async throws {
        try await withDetailsWidthFixture { fixture in
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            UserDefaults.standard.set(true, forKey: "rememberFolderLayout")
            let (controller, pane, primaryEntry, secondaryEntry, primary, companion) = try await prepare(fixture, name: name)
            let entry = secondary ? secondaryEntry : primaryEntry
            let capturedName = try #require(entry.tags.first).name
            let owner = secondary ? pane.browser : controller.browser
            let other = secondary ? controller.browser : pane.browser
            let folder = try #require(secondary ? pane.location : controller.history.current)
            let otherHistory = secondary ? controller.history : pane.history
            let otherOptions = secondary ? controller.options : pane.options
            if secondary { pane.options.sort = .size; pane.options.ascending = false }
            else { controller.options.sort = .size; controller.options.ascending = false }
            let ownerOptions = secondary ? pane.options : controller.options
            let ownerHistory = secondary ? pane.history : controller.history
            controller.scopedTagDirectoryPicker = { _, _ in Issue.record("Details tag action must not open a directory picker") }
            other.select(urls: other.entries.map(\.url))
            let otherSelection = other.selected
            controller.secondaryIsActive = !secondary
            controller.inspector.update(other.selected)
            controller.filePreview.updateSelection(other.selected)
            let inspector = textFields(in: controller.inspector.view)
            let preview = textFields(in: controller.filePreview.view)
            #expect(inspector.contains(other.selected[0].name))
            let active = controller.secondaryIsActive
            let rendered = try cell(owner)
            let control = try button(rendered)
            #expect(control.isEnabled)
            #expect(control.acceptsFirstResponder)
            #expect(control.accessibilityRole() == .button)
            #expect(control.accessibilityLabel()?.contains(capturedName) == true)
            #expect(control.toolTip == "Find tag “\(capturedName)” in the indexed folder/subfolders")
            #expect(control.target === control)
            try deliver(control)
            let scope = try ScopedTagLocation(tag: capturedName, roots: [folder])
            #expect((secondary ? pane.route : controller.history.location) == .scopedTag(scope))
            let search = secondary ? pane.scopedTagSearch : controller.scopedTagSearch
            #expect(search.state.request?.tag == capturedName)
            #expect(search.state.request?.roots == [folder])
            #expect(owner.isSuspended)
            #expect(controller.secondaryIsActive == active)
            #expect((secondary ? controller.history : pane.history) == otherHistory)
            #expect((secondary ? controller.options : pane.options) == otherOptions)
            #expect(other.selected == otherSelection)
            #expect(textFields(in: controller.inspector.view) == inspector)
            #expect(textFields(in: controller.filePreview.view) == preview)
            #expect((secondary ? pane.options : controller.options) == ownerOptions)
            fixture.track(search)
            let queryOwner = search.queryOwner
            if secondary { pane.goBack() }
            else { controller.secondaryIsActive = false; controller.goBack(nil) }
            let request = await (secondary ? companion : primary).next()
            await request.deliver([entry], finished: true)
            request.finish()
            await (secondary ? pane.task : controller.listingTask)?.value
            await queryOwner?.pendingMetadataWork?.value
            #expect((secondary ? pane.route : controller.history.location) == .folder(folder))
            var expectedHistory = ownerHistory
            expectedHistory.visit(.scopedTag(scope))
            expectedHistory.goBack()
            #expect((secondary ? pane.history : controller.history) == expectedHistory)
            #expect((secondary ? pane.options : controller.options) == ownerOptions)
            #expect((secondary ? controller.history : pane.history) == otherHistory)
            #expect(other.selected == otherSelection)
            #expect(!owner.isSuspended)
        }
    }

    @Test(arguments: [false, true], ["pending", "listing", "entry", "tag", "detached", "rebound", "home", "closed", "stopped", "replaced"])
    func staleNativeActionIsRejected(_ secondary: Bool, _ invalidation: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let (controller, pane, primaryEntry, secondaryEntry, primary, companion) = try await prepare(fixture, name: "Original")
            let entry = secondary ? secondaryEntry : primaryEntry
            let owner = secondary ? pane.browser : controller.browser
            let rendered = try cell(owner)
            let control = try button(rendered)
            let search = secondary ? pane.scopedTagSearch : controller.scopedTagSearch
            controller.secondaryIsActive = !secondary
            switch invalidation {
            case "pending":
                if secondary { pane.navigate(fixture.root) } else { controller.navigate(fixture.root) }
            case "listing":
                if secondary { pane.refresh() } else { controller.refresh(nil) }
                let request = await (secondary ? companion : primary).next()
                await request.deliver([entry], finished: true)
                request.finish()
                await (secondary ? pane.task : controller.listingTask)?.value
            case "entry":
                owner.entries = [entry]
            case "tag":
                if let folder = controller.history.current { _ = controller.watcherRefreshCallback(for: folder, refresh: {}) }
                if let folder = pane.location { _ = pane.watcherRefreshCallback(for: folder, refresh: {}) }
                try FileTags.write([FileTag("Replacement", color: 6)], to: entry.url)
                owner.entries = [try FileEntry(url: entry.url)]
            case "detached": rendered.removeFromSuperview()
            case "rebound": rendered.configure(tags: [FileTag("Replacement")], font: .systemFont(ofSize: 13), rowHeight: 30)
            case "home":
                if secondary { pane.navigate(.home) } else { controller.showHome() }
            case "closed": controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            case "stopped":
                if secondary { pane.stop() } else { owner.suspendFolderSurface() }
            case "replaced":
                if secondary {
                    await pane.task?.value
                    let fits = [pane.browser.detailsFitTask, pane.browser.automaticDetailsFitTask].compactMap { $0 }
                    let addresses = Array(pane.address.folderTasks.values)
                    pane.browser.suspendFolderSurface()
                    pane.address.cancelPendingWork()
                    for task in fits + addresses { task.cancel(); await task.value }
                    await pane.drainGitStatus()
                    await pane.browser.gitCommitDetails.shutdown()
                    controller.openCompanion(.home)
                    #expect(controller.companion !== pane)
                    controller.companion?.address.readFolders = { _, _ in [] }
                } else { owner.entries = [] }
            default: Issue.record("Unknown invalidation")
            }
            let route = secondary ? pane.route : controller.history.location
            try deliver(control)
            #expect(search.state.request == nil)
            #expect((secondary ? pane.route : controller.history.location) == route)
        }
    }

    @Test func fontRefreshPreservesActionWhileOldAndEmptyBindingsRejectDelivery() throws {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 30))
        let rendered = DetailsTagCell(frame: parent.bounds)
        parent.addSubview(rendered)
        let tag = FileTag(" Full \"name\", 東京 ", color: 4)
        rendered.configure(tags: [tag], font: .systemFont(ofSize: 13), rowHeight: 30)
        var delivered: [FileTag] = []
        rendered.bindActivation { delivered.append($0) }
        rendered.layoutSubtreeIfNeeded()
        let old = try button(rendered)
        rendered.configure(tags: [tag], font: .systemFont(ofSize: 18), rowHeight: 30)
        rendered.layoutSubtreeIfNeeded()
        let current = try button(rendered)
        try deliver(old)
        #expect(delivered.isEmpty)
        current.isEnabled = false
        #expect(!current.accessibilityPerformPress())
        #expect(delivered.isEmpty)
        current.isEnabled = true
        current.isHidden = true
        #expect(!current.accessibilityPerformPress())
        #expect(delivered.isEmpty)
        current.isHidden = false
        #expect(current.accessibilityPerformPress())
        #expect(delivered == [tag])
        rendered.configure(tags: [], font: .systemFont(ofSize: 18), rowHeight: 30)
        try deliver(current)
        #expect(delivered == [tag])
        #expect(rendered.subviews.isEmpty)
        #expect(rendered.accessibilityValue() == nil)
        #expect(rendered.hitTest(NSPoint(x: 4, y: 4)) == nil)
    }
}
}
