import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private actor TagCellProviderCalls {
    private(set) var listings = 0
    private(set) var git = 0
    func listed() { listings += 1 }
    func readGit() -> GitSnapshot? { git += 1; return nil }
}

extension AppKitWindowTests {
@Suite @MainActor
struct DetailsTagCellTests {
    private func cell(_ browser: FileBrowser, entry: FileEntry) throws -> DetailsTagCell {
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
        let row = try #require(browser.entries.firstIndex { $0.url == entry.url })
        browser.table.scrollRowToVisible(row)
        browser.table.layoutSubtreeIfNeeded()
        return try #require(browser.table.view(atColumn: column, row: row, makeIfNecessary: true) as? DetailsTagCell)
    }

    private func expectTags(_ cell: DetailsTagCell, _ tags: [FileTag]) throws {
        cell.layoutSubtreeIfNeeded()
        #expect(cell.subviews.count == tags.count)
        let value = tags.isEmpty ? nil : tags.map(\.name).joined(separator: ", ")
        #expect(cell.toolTip == value)
        #expect(cell.accessibilityRole() == .group)
        #expect(cell.accessibilityLabel() == (tags.isEmpty ? nil : "Tags"))
        #expect(cell.accessibilityValue() as? String == value)
        #expect(cell.accessibilityHelp() == value)
        #expect(cell.imageView == nil)
        #expect(cell.textField == nil)
        for (chip, tag) in zip(cell.subviews, tags) {
            chip.layoutSubtreeIfNeeded()
            let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
            let image = try #require(chip.subviews.compactMap { $0 as? NSImageView }.first)
            #expect(label.stringValue == tag.name)
            #expect(label.lineBreakMode == .byTruncatingTail)
            let button = try #require(chip as? NSButton)
            #expect(button.accessibilityRole() == .button)
            #expect(button.accessibilityLabel() == "Find tag “\(tag.name)” in this folder and subfolders")
            #expect(button.toolTip == "Find tag “\(tag.name)” in the indexed folder/subfolders")
            #expect(label.toolTip == button.toolTip)
            #expect(image.toolTip == button.toolTip)
            #expect(image.image != nil)
            #expect(image.alignmentRect(forFrame: image.frame).size == image.frame.size)
            #expect(image.frame.width <= 16)
            #expect(label.frame.width <= 200)
            #expect(label.frame.maxX <= chip.bounds.maxX)
            #expect(image.frame.maxX <= chip.bounds.maxX)
            #expect(chip.frame.maxX <= cell.bounds.maxX)
            #expect(chip.frame.maxY <= cell.bounds.maxY)
            #expect(button.action != nil)
            #expect(button.target === button)
            #expect(button.acceptsFirstResponder == button.isEnabled)
        }
    }

    @Test func bothPanesRenderCachedTagsAndFreezeFitUntilAcceptedRefresh() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Tags")
            let tags: [[FileTag]] = [[], [FileTag("Work", color: 6)],
                [FileTag("Review", color: 4), FileTag("First captured", color: 2)],
                (0...7).map { FileTag("Color \($0)", color: $0) },
                [FileTag(String(repeating: "Long tag ", count: 60), color: 7)],
                (0..<5).map { FileTag("\($0) " + String(repeating: "Wide ", count: 60), color: $0) }]
            var entries: [FileEntry] = []
            for (index, values) in tags.enumerated() {
                let url = folder.appendingPathComponent("Row\(index).txt")
                try Data([65]).write(to: url)
                try FileTags.write(values, to: url)
                entries.append(try FileEntry(url: url))
            }
            let primary = fixture.listing(), secondary = fixture.listing()
            let primaryRead = primary.operation, secondaryRead = secondary.operation
            let calls = TagCellProviderCalls()
            let controller = fixture.window(
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                readDirectory: { url, options, receive in
                    await calls.listed()
                    try await primaryRead(url, options, receive)
                }, gitReader: { _ in await calls.readGit() })
            controller.navigate(folder)
            let first = await primary.next()
            await first.deliver(entries, finished: true)
            first.finish()
            await controller.listingTask?.value
            await controller.gitTask?.value
            controller.openCompanion(.folder(folder), readDirectory: { url, options, receive in
                await calls.listed()
                try await secondaryRead(url, options, receive)
            })
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            let second = await secondary.next()
            await second.deliver(entries, finished: true)
            second.finish()
            await pane.task?.value
            await pane.gitTask?.value
            let baselineListings = await calls.listings
            let baselineGit = await calls.git
            #expect(baselineListings == 2)
            #expect(baselineGit == 2)
            let browsers = [controller.browser, pane.browser]
            let frozen = browsers.map { $0.detailsPresentation() }
            let oldEntry = entries[1]
            let frozenWidth = frozen[0].width(oldEntry, column: .tags)
            // Retire both real watcher callbacks before changing fixture metadata.
            _ = controller.watcherRefreshCallback(for: folder, refresh: {})
            _ = pane.watcherRefreshCallback(for: folder, refresh: {})
            try FileTags.write([FileTag("Changed on disk with a wider name", color: 3)], to: oldEntry.url)
            let identity = controller.navigationIdentity
            let paneIdentity = pane.navigationIdentity
            let options = controller.options
            let paneOptions = pane.options
            let history = controller.history
            let paneHistory = pane.history
            let activePane = controller.secondaryIsActive
            let preferences = fixture.defaults.dictionaryRepresentation()
            for (index, browser) in browsers.enumerated() {
                browser.editDetailsColumn(.tags, visible: true)
                browser.acceptDetailsWidths(["tags": 800])
                browser.select(urls: [entries[2].url])
                let selection = browser.table.selectedRowIndexes
                let sort = browser.table.sortDescriptors
                for format in [DateTimeFormat.system, .universal, .application] {
                    browser.setDateTimeFormat(format)
                    #expect(browser.table.selectedRowIndexes == selection, "Date-format reproject preserves selection")
                    let tagColumn = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
                    browser.table.reloadData(forRowIndexes: IndexSet(entries.indices), columnIndexes: IndexSet(integer: tagColumn))
                    #expect(browser.table.selectedRowIndexes == selection, "Tag-cell redraw preserves selection")
                    for entry in entries {
                        let rendered = try cell(browser, entry: entry)
                        try expectTags(rendered, entry.tags)
                        let geometry = DetailsTagLayout(tags: entry.tags, font: frozen[index].font, rowHeight: frozen[index].rowHeight)
                        #expect(frozen[index].width(entry, column: .tags) == geometry.width)
                    }
                    await browser.fitDetailsColumns(columns: [.tags], context: DetailsWidthEditContext(isCurrent: { true }, save: { _ in }))
                    #expect(browser.desiredDetailsWidths["tags"] == 800)
                    let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
                    browser.table.moveColumn(column, toColumn: column == 0 ? 1 : 0)
                    #expect(browser.table.selectedRowIndexes == selection, "Column move preserves selection")
                }
                #expect(browser.table.selectedRowIndexes == selection)
                #expect(browser.table.sortDescriptors == sort)
                #expect(frozen[index].width(oldEntry, column: .tags) == frozenWidth)
                browser.editDetailsColumn(.tags, visible: false)
                browser.acceptDetailsWidths(["tags": 217])
                await browser.fitDetailsColumns(context: DetailsWidthEditContext(isCurrent: { true }, save: { _ in }))
                #expect(browser.desiredDetailsWidths["tags"] == 217)
                browser.editDetailsColumn(.tags, visible: true)
            }
            #expect(controller.navigationIdentity == identity)
            #expect(pane.navigationIdentity == paneIdentity)
            #expect(controller.options == options)
            #expect(pane.options == paneOptions)
            #expect(controller.history == history)
            #expect(pane.history == paneHistory)
            #expect(controller.secondaryIsActive == activePane)
            #expect(NSDictionary(dictionary: fixture.defaults.dictionaryRepresentation()).isEqual(to: preferences))
            for browser in browsers {
                browser.acceptDetailsWidths(["tags": 800])
                browser.select(urls: [entries[2].url])
            }
            let fontSelections = browsers.map { $0.table.selectedRowIndexes }
            let visibleCells = try browsers.map { try cell($0, entry: entries[2]) }
            for size in [13, 18, 24, 13] {
                UserDefaults.standard.set(size, forKey: "explorerTextSize")
                fixture.defaults.set(size, forKey: "explorerTextSize")
                fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "explorerTextSize")
                for (index, browser) in browsers.enumerated() {
                    let rendered = visibleCells[index]
                    #expect(rendered.isDescendant(of: browser.table))
                    let presentation = browser.detailsPresentation()
                    let expected = DetailsTagLayout(tags: entries[2].tags, font: presentation.font, rowHeight: presentation.rowHeight)
                    let actual = try #require(rendered.geometry)
                    #expect(actual.font == expected.font)
                    #expect(actual.chipWidths == expected.chipWidths)
                    #expect(presentation.width(entries[2], column: .tags) == actual.width)
                    rendered.layoutSubtreeIfNeeded()
                    #expect(rendered.bounds.width >= expected.chipWidths[0] + DetailsTagLayout.inset * 2)
                    #expect(rendered.subviews.first?.frame.width == expected.chipWidths.first)
                    for chip in rendered.subviews {
                        let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
                        #expect(label.font == expected.font)
                    }
                    #expect(browser.table.selectedRowIndexes == fontSelections[index])
                    try expectTags(rendered, entries[2].tags)
                }
            }
            #expect(controller.navigationIdentity == identity)
            #expect(pane.navigationIdentity == paneIdentity)
            #expect(controller.history == history)
            #expect(pane.history == paneHistory)
            #expect(await calls.listings == baselineListings)
            #expect(await calls.git == baselineGit)
            #expect(try FileTags.read(oldEntry.url) == [FileTag("Changed on disk with a wider name", color: 3)])
            entries[1] = try FileEntry(url: oldEntry.url)
            controller.refresh(nil)
            let refresh = await primary.next()
            await refresh.deliver(entries, finished: true)
            refresh.finish()
            await controller.listingTask?.value
            pane.refresh()
            let companionRefresh = await secondary.next()
            await companionRefresh.deliver(entries, finished: true)
            companionRefresh.finish()
            await pane.task?.value
            for browser in browsers {
                browser.editDetailsColumn(.tags, visible: true)
                try expectTags(cell(browser, entry: entries[1]), entries[1].tags)
                #expect(browser.detailsPresentation().width(entries[1], column: .tags) > frozenWidth)
            }
            #expect(frozen[0].width(oldEntry, column: .tags) == frozenWidth)
        }
    }

    @Test func actualCellRebindsPaletteClipsCompactRowsAndUsesNativeSelectionColors() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Rebind")
            let url = folder.appendingPathComponent("Tagged.txt")
            try Data([65]).write(to: url)
            try FileTags.write([FileTag("Original", color: 6)], to: url)
            let entry = try FileEntry(url: url)
            let source = fixture.listing()
            let controller = fixture.window(listing: source,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver([entry], finished: true)
            request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            browser.editDetailsColumn(.tags, visible: true)
            let rendered = try cell(browser, entry: entry)
            let colors: [NSColor] = [.secondaryLabelColor, .systemGray, .systemGreen, .systemPurple,
                                     .systemBlue, .systemYellow, .systemRed, .systemOrange, .secondaryLabelColor]
            let palette = (0...7).map { FileTag("Color \($0)", color: $0) } + [FileTag("Unknown", color: 99)]
            let long = [FileTag(String(repeating: "Wide name ", count: 80), color: 4), FileTag("Second", color: 2)]
            for values in [[], long, Array(repeating: long[0], count: 10)] {
                let geometry = DetailsTagLayout(tags: values, font: .systemFont(ofSize: 13), rowHeight: 30)
                rendered.configure(tags: values, font: .systemFont(ofSize: 13), rowHeight: 30)
                rendered.frame = NSRect(x: 0, y: 0, width: geometry.width, height: 30)
                try expectTags(rendered, values)
                let fit = await DetailsColumnFit.measure(rowCount: 1, columns: [.tags], headers: ["tags": 70],
                    isCurrent: { true }, width: { _, _ in geometry.width })
                #expect(fit?["tags"] == min(800, max(70, geometry.width)))
            }
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                rendered.appearance = NSAppearance(named: appearance)
                for rowHeight in [CGFloat(18), 24, 30] {
                    for fontSize in [CGFloat(11), 28] {
                        let font = NSFont.systemFont(ofSize: fontSize)
                        for values in [palette, [], long, [FileTag("Single", color: 6)], []] {
                            for width in [CGFloat(0), 20, 70, 800] {
                                rendered.configure(tags: values, font: font, rowHeight: rowHeight)
                                rendered.frame = NSRect(x: 0, y: 0, width: width, height: rowHeight)
                                try expectTags(rendered, values)
                                for selected in [true, false] {
                                    rendered.backgroundStyle = selected ? .emphasized : .normal
                                    for (chip, tag) in zip(rendered.subviews, values) {
                                        let image = try #require(chip.subviews.compactMap { $0 as? NSImageView }.first)
                                        let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
                                        let expected = colors[tag.color == 99 ? 8 : tag.color]
                                        #expect(image.contentTintColor == (selected ? .alternateSelectedControlTextColor : expected))
                                        #expect(label.textColor == (selected ? .alternateSelectedControlTextColor : .labelColor))
                                        #expect(label.font!.pointSize <= rowHeight - 6)
                                    }
                                }
                            }
                        }
                        let geometry = DetailsTagLayout(tags: long, font: font, rowHeight: rowHeight)
                        rendered.configure(tags: long, font: font, rowHeight: rowHeight)
                        rendered.frame = NSRect(x: 0, y: 0, width: geometry.width, height: rowHeight)
                        rendered.layoutSubtreeIfNeeded()
                        #expect(rendered.subviews.map(\.frame.width) == geometry.chipWidths)
                        #expect(rendered.subviews.last!.frame.maxX + DetailsTagLayout.inset == geometry.width)
                        #expect(geometry.chipWidths[0] == 16 + geometry.glyphSize + 8 + 200 + DetailsTagLayout.chipGap + geometry.actionWidth)
                        for chip in rendered.subviews {
                            chip.layoutSubtreeIfNeeded()
                            let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
                            #expect(label.frame.width == min(200, ceil(label.cell!.cellSize.width)))
                        }
                    }
                }
            }
            browser.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            #expect(browser.selected.map(\.url) == [entry.url])
            let dragged = browser.tableView(browser.table, pasteboardWriterForRow: 0) as? NSURL
            #expect(dragged == entry.url as NSURL)
        }
    }
}
}
