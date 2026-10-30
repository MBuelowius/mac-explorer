import AppKit
import ExplorerCore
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
            application.connectCutPresentation(browser)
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
