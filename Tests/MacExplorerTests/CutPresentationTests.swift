import AppKit
@testable import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private final class PresentationContents: CutClipboardContents {
    var changeCount = 0
    var fileURLs: [URL] = []
    var reject = false

    func replaceFileURLs(_ urls: [URL], ifUnchanged count: Int) -> Int? {
        guard count == changeCount, !reject else { return nil }
        fileURLs = urls
        changeCount += 1
        return changeCount
    }
}

@MainActor
private func withCutPresentation(_ body: (CutClipboard, PresentationContents, [FileEntry]) throws -> Void) throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    application.delegate = nil
    defer { application.delegate = previousDelegate }
    let root = try AppKitWindowTests.temporaryRoot("CutPresentation-\(UUID().uuidString)")
    defer {
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }
    let entries = try ["source", "other"].map { name in
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return try FileEntry(url: url)
    }
    let contents = PresentationContents()
    try body(CutClipboard(contents: contents), contents, entries)
}

extension AppKitWindowTests {
@Suite @MainActor
struct CutPresentationTests {
    @Test func standardPathAliasDimsTheSameListedSource() throws {
        try withCutPresentation { clipboard, _, _ in
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("CutAlias-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer {
                do { try FileManager.default.removeItem(at: root) }
                catch { Issue.record(error) }
            }
            let entry = try FileEntry(url: root)
            let path = entry.url.path
            let alias = URL(fileURLWithPath: path.hasPrefix("/private/var/") ? String(path.dropFirst(8)) : "/private" + path,
                            isDirectory: true)
            #expect(alias != entry.url)
            #expect(alias.standardizedFileURL == entry.url.standardizedFileURL)
            let browser = FileBrowser()
            _ = browser.view
            browser.observeCutSources(clipboard)
            browser.display([entry])
            try clipboard.write([alias], cut: true)
            let cell = try #require(browser.tableView(browser.table, viewFor: browser.table.tableColumns[0], row: 0) as? FileCell)
            #expect(cell.imageView?.alphaValue == 0.4 && cell.textField?.textColor?.alphaComponent == 0.4)
        }
    }

    @Test func reentrantOwnershipChangeLeavesEveryObserverOnTheNewestSnapshot() throws {
        try withCutPresentation { clipboard, _, entries in
            let owners = (0..<4).map { _ in NSObject() }
            var received: [Int: [URL]] = [:]
            var replaceOnDelivery = false
            let tokens = owners.enumerated().map { index, owner in
                clipboard.observeSources(owner: owner) { urls in
                    received[index] = urls
                    if replaceOnDelivery && urls == [entries[0].url] {
                        replaceOnDelivery = false
                        do { try clipboard.write([entries[1].url], cut: true) }
                        catch { Issue.record(error) }
                    }
                }
            }
            defer { for token in tokens { clipboard.removeSourceObserver(token) } }
            replaceOnDelivery = true
            try clipboard.write([entries[0].url], cut: true)
            #expect(received.count == owners.count)
            #expect(received.values.allSatisfy { $0 == [entries[1].url] })
            clipboard.reconcile()
            #expect(received.values.allSatisfy { $0 == [entries[1].url] })
            withExtendedLifetime(owners) {}
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.details, .icons, .list, .tiles])
    func attachedViewsRepaintWithoutReloadAndContextSelectionRetainsDimming(_ mode: FileBrowser.ViewMode) throws {
        try withCutPresentation { clipboard, _, entries in
            let browser = FileBrowser()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = browser
            defer { window.contentViewController = nil; window.close() }
            browser.viewMode = mode
            browser.observeCutSources(clipboard)
            browser.display(entries)
            window.setContentSize(NSSize(width: 800, height: 500))
            window.orderFront(nil)
            window.layoutIfNeeded()
            browser.view.layoutSubtreeIfNeeded()
            browser.collection.layoutSubtreeIfNeeded()
            browser.select(urls: [entries[1].url])
            var selectionChanges = 0
            browser.selectionChanged = { _ in selectionChanges += 1 }

            let image: NSImageView
            let label: NSTextField
            let displayed: NSView
            if mode == .details {
                let cell = try #require(browser.table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? FileCell)
                image = try #require(cell.imageView)
                label = try #require(cell.textField)
                displayed = cell
            } else {
                let item = try #require(browser.collection.item(at: IndexPath(item: 0, section: 0)))
                image = try #require(item.imageView)
                label = try #require(item.textField)
                displayed = item.view
            }
            #expect(displayed.window === window)
            try clipboard.write([entries[0].url], cut: true)
            #expect(image.alphaValue == 0.4 && label.textColor?.alphaComponent == 0.4)
            #expect(selectionChanges == 0 && browser.selected.map(\.url) == [entries[1].url])
            if mode != .details {
                browser.collection.prepareContext?(IndexPath(item: 0, section: 0))
                #expect(browser.selected.map(\.url) == [entries[0].url])
                #expect(image.alphaValue == 0.4 && label.textColor?.alphaComponent == 0.4)
                browser.collection.prepareContext?(nil)
                #expect(browser.selected.isEmpty)
                #expect(image.alphaValue == 0.4 && label.textColor?.alphaComponent == 0.4)
            }
            let changes = selectionChanges
            try clipboard.write([entries[1].url], cut: false)
            #expect(image.alphaValue == 1 && label.textColor?.alphaComponent == 1)
            #expect(selectionChanges == changes && browser.entries == entries)
            if mode == .details {
                #expect(browser.table.view(atColumn: 0, row: 0, makeIfNecessary: false) === displayed)
            } else {
                #expect(browser.collection.item(at: IndexPath(item: 0, section: 0))?.view === displayed)
            }
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.details, .icons, .list, .tiles])
    func sourceAndNonSourceAcrossSelectionAndRefresh(_ mode: FileBrowser.ViewMode) throws {
        try withCutPresentation { clipboard, _, entries in
            let browser = FileBrowser()
            _ = browser.view
            browser.viewMode = mode
            browser.observeCutSources(clipboard)
            browser.display(entries)
            try clipboard.write([entries[0].url], cut: true)
            let status = browser.status.stringValue
            for selected in [false, true] {
                browser.select(urls: selected ? [entries[0].url] : [])
                for row in entries.indices {
                    let expected: CGFloat = row == 0 ? 0.4 : 1
                    if mode == .details {
                        let cell = try #require(browser.tableView(browser.table, viewFor: browser.table.tableColumns[0], row: row) as? FileCell)
                        cell.backgroundStyle = selected ? .emphasized : .normal
                        #expect(cell.imageView?.alphaValue == expected)
                        #expect(cell.textField?.textColor?.alphaComponent == expected)
                        #expect(cell.alphaValue == 1 && cell.textField?.alphaValue == 1)
                        let metadata = try #require(browser.tableView(browser.table, viewFor: browser.table.tableColumns[1], row: row) as? FileCell)
                        #expect(metadata.textField?.textColor?.alphaComponent == 1)
                    } else {
                        let path = IndexPath(item: row, section: 0)
                        let item = browser.collectionView(browser.collection, itemForRepresentedObjectAt: path)
                        item.isSelected = selected
                        browser.collectionView(browser.collection, willDisplay: item, forRepresentedObjectAt: path)
                        #expect(item.imageView?.alphaValue == expected)
                        #expect(item.textField?.textColor?.alphaComponent == expected)
                        #expect(item.view.alphaValue == 1 && item.textField?.alphaValue == 1)
                        #expect(item.textField?.drawsBackground == selected)
                        if selected { #expect(item.textField?.backgroundColor == .selectedContentBackgroundColor) }
                    }
                }
                #expect(browser.selected.map(\.url) == (selected ? [entries[0].url] : []))
            }
            browser.display(entries)
            #expect(browser.cutSourceURLs == [entries[0].url])
            #expect(browser.entries == entries && browser.status.stringValue == status)
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func reusedCollectionItemRestoresSourceAndNonSource(_ mode: FileBrowser.ViewMode) throws {
        try withCutPresentation { clipboard, _, entries in
            let browser = FileBrowser()
            _ = browser.view
            browser.viewMode = mode
            browser.observeCutSources(clipboard)
            browser.display(entries)
            try clipboard.write([entries[0].url], cut: true)
            let source = IndexPath(item: 0, section: 0)
            let other = IndexPath(item: 1, section: 0)
            let item = browser.collectionView(browser.collection, itemForRepresentedObjectAt: source)
            item.prepareForReuse()
            item.isSelected = true
            browser.collectionView(browser.collection, willDisplay: item, forRepresentedObjectAt: other)
            #expect(item.imageView?.alphaValue == 1 && item.textField?.textColor?.alphaComponent == 1)
            browser.collectionView(browser.collection, willDisplay: item, forRepresentedObjectAt: source)
            #expect(item.imageView?.alphaValue == 0.4 && item.textField?.textColor?.alphaComponent == 0.4)
            try clipboard.write([entries[1].url], cut: false)
            browser.collectionView(browser.collection, willDisplay: item, forRepresentedObjectAt: source)
            #expect(item.imageView?.alphaValue == 1 && item.textField?.textColor?.alphaComponent == 1)
        }
    }

    @Test func partialMoveKeepsRetrySourcesDimmedAcrossBrowsers() throws {
        try withCutPresentation { clipboard, _, entries in
            let first = FileBrowser(), second = FileBrowser()
            first.observeCutSources(clipboard)
            second.observeCutSources(clipboard)
            try clipboard.write(entries.map(\.url), cut: true)
            let paste = try #require(clipboard.capturePaste())
            try clipboard.complete(paste, items: [OperationItem(source: entries[0].url, outcome: .completed),
                                                OperationItem(source: entries[1].url, outcome: .failed)])
            #expect(first.cutSourceURLs == [entries[1].url] && second.cutSourceURLs == first.cutSourceURLs)
            let retry = try #require(clipboard.capturePaste())
            try clipboard.complete(retry, items: [OperationItem(source: entries[1].url, outcome: .completed)])
            #expect(first.cutSourceURLs.isEmpty && second.cutSourceURLs.isEmpty)
        }
    }

    @Test func copyRejectionAndNewerClipboardRestorePresentation() throws {
        try withCutPresentation { clipboard, contents, entries in
            let browser = FileBrowser()
            browser.observeCutSources(clipboard)
            try clipboard.write([entries[0].url], cut: true)
            try clipboard.write([entries[1].url], cut: false)
            #expect(browser.cutSourceURLs.isEmpty)
            try clipboard.write([entries[0].url], cut: true)
            contents.reject = true
            #expect(throws: CutClipboard.WriteError.self) { try clipboard.write([entries[1].url], cut: true) }
            #expect(browser.cutSourceURLs.isEmpty)
            contents.reject = false
            try clipboard.write([entries[0].url], cut: true)
            contents.changeCount += 1
            clipboard.reconcile()
            #expect(browser.cutSourceURLs.isEmpty)
            #expect(clipboard.capturePaste()?.mode == .copy)
        }
    }

    @Test func lifecycleActivationReconcilesAndConnectsNewBrowser() throws {
        try withCutPresentation { clipboard, contents, entries in
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let application = ExplorerApp(operations: FileOperations(), pasteboard: pasteboard, cutClipboard: clipboard)
            let browser = FileBrowser()
            try clipboard.write([entries[0].url], cut: true)
            browser.observeCutSources(application.cutClipboard)
            #expect(browser.cutSourceURLs == [entries[0].url])
            contents.changeCount += 1
            application.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            #expect(browser.cutSourceURLs.isEmpty)
        }
    }

    @Test func observersDoNotRetainBrowsersAndCanBeRemoved() throws {
        try withCutPresentation { clipboard, _, entries in
            weak var released: FileBrowser?
            do {
                let browser = FileBrowser()
                released = browser
                browser.observeCutSources(clipboard)
            }
            #expect(released == nil)
            let owner = NSObject()
            var deliveries = 0
            let token = clipboard.observeSources(owner: owner) { _ in deliveries += 1 }
            clipboard.removeSourceObserver(token)
            try clipboard.write([entries[0].url], cut: true)
            #expect(deliveries == 1)
        }
    }

    @Test func separateWindowsReceiveChangesWithoutReloadingOrLosingSelection() throws {
        try withCutPresentation { clipboard, _, entries in
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let application = ExplorerApp(operations: FileOperations(), pasteboard: pasteboard, cutClipboard: clipboard)
            NSApp.delegate = application
            defer { NSApp.delegate = nil }
            let browsers = [FileBrowser(), FileBrowser()]
            let windows = browsers.map { browser in
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                                      styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentViewController = browser
                return window
            }
            defer {
                for window in windows { window.contentViewController = nil; window.close() }
            }
            for browser in browsers {
                _ = browser.view
                browser.display(entries)
                browser.select(urls: [entries[1].url])
            }
            try clipboard.write([entries[0].url], cut: true)
            for browser in browsers {
                #expect(browser.cutSourceURLs == [entries[0].url])
                #expect(browser.entries == entries && browser.selected.map(\.url) == [entries[1].url])
                for mode in [FileBrowser.ViewMode.icons, .list, .tiles, .details] {
                    browser.viewMode = mode
                    #expect(browser.cutSourceURLs == [entries[0].url])
                }
            }
            try clipboard.write([entries[1].url], cut: false)
            #expect(browsers.allSatisfy { $0.cutSourceURLs.isEmpty && $0.selected.map(\.url) == [entries[1].url] })
        }
    }

    @Test func completionRejectionAndSupersededPasteReleaseOnlyCurrentVisuals() throws {
        try withCutPresentation { clipboard, contents, entries in
            let browser = FileBrowser()
            browser.observeCutSources(clipboard)
            try clipboard.write(entries.map(\.url), cut: true)
            let oldPaste = try #require(clipboard.capturePaste())
            try clipboard.write([entries[1].url], cut: true)
            try clipboard.complete(oldPaste, items: [OperationItem(source: entries[0].url, outcome: .completed)])
            #expect(browser.cutSourceURLs == [entries[1].url])
            let current = try #require(clipboard.capturePaste())
            contents.reject = true
            #expect(throws: CutClipboard.WriteError.self) {
                try clipboard.complete(current, items: [OperationItem(source: entries[1].url, outcome: .completed)])
            }
            #expect(browser.cutSourceURLs.isEmpty)
        }
    }

    @Test func retainedDetailsRowUsesCurrentURLAndCutStateOnReuse() throws {
        try withCutPresentation { clipboard, _, entries in
            let browser = FileBrowser()
            _ = browser.view
            browser.observeCutSources(clipboard)
            browser.display(entries)
            try clipboard.write([entries[0].url], cut: true)
            let row = try #require(browser.table.rowView(atRow: 0, makeIfNecessary: true))
            let cell = try #require(row.view(atColumn: 0) as? FileCell)
            browser.tableView(browser.table, didAdd: row, forRow: 1)
            #expect(cell.imageView?.alphaValue == 1 && cell.textField?.textColor?.alphaComponent == 1)
            browser.tableView(browser.table, didAdd: row, forRow: 0)
            #expect(cell.imageView?.alphaValue == 0.4)
            cell.backgroundStyle = .emphasized
            #expect(cell.textField?.textColor?.alphaComponent == 0.4)
            try clipboard.write([entries[1].url], cut: false)
            browser.tableView(browser.table, didAdd: row, forRow: 0)
            #expect(cell.imageView?.alphaValue == 1 && cell.textField?.textColor?.alphaComponent == 1)
        }
    }
}
}
