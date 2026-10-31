import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private actor GlyphStatusSource {
    let snapshot: GitSnapshot
    private(set) var calls = 0
    init(_ snapshot: GitSnapshot) { self.snapshot = snapshot }
    func read() -> GitSnapshot { calls += 1; return snapshot }
}

extension AppKitWindowTests {
@Suite @MainActor
struct GitStatusGlyphTests {
    private func cell(_ browser: FileBrowser, row: Int) throws -> FileCell {
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "git" })
        #expect(!browser.table.tableColumns[column].isHidden)
        #expect(browser.table.tableColumns[column].sortDescriptorPrototype == nil)
        return try #require(browser.table.view(atColumn: column, row: row, makeIfNecessary: true) as? FileCell)
    }

    private func expectGlyph(_ cell: FileCell, title: String) throws {
        cell.layoutSubtreeIfNeeded()
        let image = try #require(cell.imageView)
        #expect(image.image != nil)
        #expect(!image.isHidden)
        #expect(image.frame.size == NSSize(width: 16, height: 16))
        #expect(image.alignmentRect(forFrame: image.frame).size == NSSize(width: 16, height: 16))
        #expect(cell.textField?.stringValue == "")
        #expect(cell.textField?.isHidden == true)
        #expect(cell.toolTip == title)
        #expect(image.toolTip == title)
        #expect(cell.accessibilityRole() == .image)
        #expect(cell.accessibilityLabel() == title)
        #expect(cell.accessibilityValue() as? String == title)
        #expect(cell.accessibilityHelp() == title)
    }

    @Test func bothPanesRenderNativeStatesAndFreezePathsAcrossRedrawFitAndExplicitRefresh() async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = try fixture.folder("GlyphRows")
            let definitions: [(String, Character, Character, String)] = [
                ("Renamed.txt", "R", "M", "Renamed, modified"),
                ("Conflict.txt", "U", "U", "Conflict"),
                ("Added.txt", "A", " ", "Added, staged"),
                ("Deleted.txt", "D", " ", "Deleted"),
                ("Modified.txt", " ", "M", "Modified"),
                ("Untracked.txt", "?", "?", "Untracked"),
                ("Staged.txt", "M", "M", "Staged, modified")
            ]
            var entries: [FileEntry] = []
            var changes: [String: GitChange] = [:]
            for (name, index, worktree, _) in definitions {
                let url = folder.appendingPathComponent(name)
                try Data([65]).write(to: url)
                entries.append(try FileEntry(url: url))
                changes[url.path] = GitChange(index: index, worktree: worktree)
            }
            let summary = folder.appendingPathComponent("Summary", isDirectory: true)
            try FileManager.default.createDirectory(at: summary, withIntermediateDirectories: false)
            changes[summary.appendingPathComponent("One.txt").path] = GitChange(index: "A", worktree: " ")
            changes[summary.appendingPathComponent("Two.txt").path] = GitChange(index: "?", worktree: "?")
            entries.append(try FileEntry(url: summary))
            let clean = folder.appendingPathComponent("Clean.txt")
            try Data([65]).write(to: clean)
            entries.append(try FileEntry(url: clean))
            let link = folder.appendingPathComponent("Link.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: entries[0].url)
            entries.append(try FileEntry(url: link))
            let snapshot = GitSnapshot(root: folder, metadata: folder.appendingPathComponent(".git"),
                branch: "fixture", author: nil, message: nil, committed: nil, changes: changes)
            let source = GlyphStatusSource(snapshot)
            let primary = fixture.listing(), secondary = fixture.listing()
            let controller = fixture.window(listing: primary,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                gitReader: { _ in await source.read() })
            controller.navigate(folder)
            let first = await primary.next()
            await first.deliver(entries, finished: true); first.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            controller.openCompanion(.folder(folder), readDirectory: secondary.operation)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            let second = await secondary.next()
            await second.deliver(entries, finished: true); second.finish()
            await pane.task?.value
            await pane.gitTask?.value
            let baseline = await source.calls
            #expect(baseline == 2)
            let browsers = [controller.browser, pane.browser]
            let captured = browsers.map { $0.detailsPresentation() }
            let capturedEntry = entries[0]
            let fit = { captured[0].width(capturedEntry, column: .git) }
            _ = controller.watcherRefreshCallback(for: folder, refresh: {})
            _ = pane.watcherRefreshCallback(for: folder, refresh: {})
            try FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: entries[1].url)
            #expect(snapshot.itemStatus(for: link).title == "Conflict")

            for browser in browsers {
                let nameColumn = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "name" })
                let nameCell = try #require(browser.table.view(atColumn: nameColumn, row: 0, makeIfNecessary: true) as? FileCell)
                let fileIconTint = nameCell.imageView?.contentTintColor
                nameCell.backgroundStyle = .emphasized
                #expect(nameCell.imageView?.contentTintColor == fileIconTint)
                nameCell.backgroundStyle = .normal
                #expect(nameCell.imageView?.contentTintColor == fileIconTint)
                for format in [DateTimeFormat.system, .universal, .application] {
                    browser.setDateTimeFormat(format)
                    browser.table.reloadData()
                    browser.view.window?.contentView?.layoutSubtreeIfNeeded()
                    browser.table.layoutSubtreeIfNeeded()
                    for (row, definition) in definitions.enumerated() {
                        let rendered = try cell(browser, row: row)
                        try expectGlyph(rendered, title: definition.3)
                        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                            rendered.appearance = NSAppearance(named: appearance)
                            rendered.backgroundStyle = .emphasized
                            #expect(rendered.imageView?.contentTintColor == .alternateSelectedControlTextColor)
                            rendered.backgroundStyle = .normal
                            #expect(rendered.imageView?.contentTintColor == .labelColor)
                        }
                    }
                    let summaryCell = try cell(browser, row: 7)
                    #expect(summaryCell.textField?.stringValue == "2 changes")
                    #expect(summaryCell.imageView?.image == nil)
                    #expect(summaryCell.toolTip == "2 changes")
                    #expect(summaryCell.accessibilityRole() == .staticText)
                    #expect(summaryCell.accessibilityValue() as? String == "2 changes")
                    let cleanCell = try cell(browser, row: 8)
                    #expect(cleanCell.textField?.stringValue == "")
                    #expect(cleanCell.imageView?.image == nil)
                    #expect(cleanCell.toolTip == nil)
                    #expect(cleanCell.accessibilityLabel() == nil)
                    #expect(cleanCell.accessibilityValue() == nil)
                    try expectGlyph(cell(browser, row: 9), title: "Renamed, modified")
                    let icon = browser.collectionView(browser.collection, itemForRepresentedObjectAt: IndexPath(item: 9, section: 0))
                    #expect(icon.view.toolTip == "Link.txt\nRenamed, modified")
                    let presentation = browser.detailsPresentation()
                    #expect(presentation.width(entries[0], column: .git) == 32)
                    #expect(presentation.width(entries[1], column: .git) == 32)
                    #expect(presentation.width(entries[6], column: .git) == 32)
                    #expect(presentation.width(entries[7], column: .git) == presentation.width(of: "2 changes", column: .git))
                    #expect(presentation.width(entries[7], column: .git) > presentation.width(entries[6], column: .git))
                    await browser.fitDetailsColumns(columns: [.git], context: DetailsWidthEditContext(isCurrent: { true }, save: { _ in }))
                    let gitColumn = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "git" })
                    browser.table.moveColumn(gitColumn, toColumn: gitColumn == 0 ? 1 : 0)
                }
            }
            let fileFit = await DetailsColumnFit.measure(rowCount: 1, columns: [.git], headers: ["git": 70],
                isCurrent: { true }, width: { _, id in captured[0].width(entries[6], column: id) })
            let folderFit = await DetailsColumnFit.measure(rowCount: 1, columns: [.git], headers: ["git": 70],
                isCurrent: { true }, width: { _, id in captured[0].width(entries[7], column: id) })
            #expect(fileFit?["git"] == 70)
            #expect(folderFit?["git"] == DetailsSizingColumn.git.validated(captured[0].width(of: "2 changes", column: .git)))
            let fittedFolderWidth = try #require(folderFit?["git"])
            let fittedFileWidth = try #require(fileFit?["git"])
            #expect(fittedFolderWidth > fittedFileWidth)
            #expect(await source.calls == baseline)
            #expect(fit() == 32)
            controller.refreshGit(nil)
            await controller.gitTask?.value
            pane.refreshGit()
            await pane.gitTask?.value
            #expect(await source.calls == baseline + 2)
            for browser in browsers {
                browser.table.layoutSubtreeIfNeeded()
                try expectGlyph(cell(browser, row: 9), title: "Conflict")
                #expect(browser.detailsPresentation().gitStatuses[link.path]?.kind == .conflict)
            }
            #expect(captured[0].gitStatuses[link.path]?.kind == .renamed)
            #expect(captured[1].gitStatuses[link.path]?.title == "Renamed, modified")
            #expect(fit() == 32)

            let reused = try cell(controller.browser, row: 0)
            let folderStatus = snapshot.itemStatus(for: summary)
            let stagedStatus = snapshot.itemStatus(for: entries[6].url)
            for status in [folderStatus, stagedStatus, folderStatus, .clean, stagedStatus, .clean] {
                reused.configureGitStatus(status)
                reused.layoutSubtreeIfNeeded()
                #expect(reused.toolTip == (status.title.isEmpty ? nil : status.title))
                #expect(reused.accessibilityLabel() == (status.title.isEmpty ? nil : status.title))
                #expect(reused.accessibilityValue() as? String == (status.title.isEmpty ? nil : status.title))
                #expect(reused.imageView?.toolTip == reused.toolTip)
                if case .summary = status.kind {
                    #expect(reused.textField?.stringValue == status.title)
                    #expect(reused.textField?.isHidden == false)
                    #expect(reused.imageView?.image == nil)
                } else if status == .clean {
                    #expect(reused.imageView?.image == nil)
                    #expect(reused.imageView?.isHidden == true)
                    #expect(reused.textField?.stringValue == "")
                    #expect(reused.textField?.toolTip == nil)
                    #expect(reused.accessibilityHelp() == nil)
                } else { try expectGlyph(reused, title: status.title) }
            }
        }
    }
}
}
