import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

extension AppKitWindowTests {
@Suite @MainActor
struct DetailsColumnSizingTests {
    @Test func numericValidationInheritanceAndNativeLimits() {
        #expect(DetailsSizingColumn.allCases.count == 12)
        #expect(DetailsColumn.allCases.count == 11)
        #expect(DetailsColumn(rawValue: "name") == nil)
        let invalid: [String: Any] = ["name": true, "modified": "200", "created": Double.nan,
                                      "kind": Double.infinity, "size": 0, "tags": -4, "unknown": 300]
        #expect(DetailsSizingColumn.decode(invalid).isEmpty)
        #expect(DetailsSizingColumn.decode([:]).isEmpty)
        #expect(DetailsSizingColumn.decode(["name": 1, "modified": 900, "created": 125.5]) ==
                ["name": 150, "modified": 800, "created": 125.5])
        #expect(DetailsSizingColumn.defaults == ["name": 250, "modified": 140, "created": 140,
                                               "kind": 110, "size": 70, "tags": 100, "git": 110, "path": 200, "gitAuthorDetails": 200, "gitDateDetails": 200, "gitMessageDetails": 200, "gitSHADetails": 200])
        for id in DetailsSizingColumn.allCases {
            #expect(id.validated(.infinity) == nil)
            #expect(id.validated(.nan) == nil)
            #expect(id.validated(0) == nil)
            #expect(id.validated(1) == id.minimum)
            #expect(id.validated(10000) == id.maximum)
        }
    }

    @Test func exactTextUsesFontCompositeNameAndSharedCellStrings() async throws {
        try await withDetailsWidthFixture { fixture in
            var entries = try fixture.entries(in: fixture.root.appendingPathComponent("Rows"))
            try FileTags.write([FileTag("Work"), FileTag("Review")], to: entries[0].url)
            entries[0] = try FileEntry(url: entries[0].url)
            let browser = FileBrowser()
            browser.home.standardLocations = { [] }
            browser.loadViewIfNeeded()
            defer { browser.suspendFolderSurface() }
            browser.entries = entries
            let presentation = browser.detailsPresentation()
            let entry = entries[0]
            #expect(presentation.text(entry, column: .name) == entry.name)
            #expect(presentation.text(entry, column: .tags) == entry.tags.map(\.name).joined(separator: ", "))
            #expect(presentation.text(entry, column: .tags) == "Work, Review")
            #expect(presentation.text(entry, column: .size) == ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
            for id in [DetailsSizingColumn.modified, .created, .kind, .size] {
                let column = try #require(browser.table.tableColumn(withIdentifier: .init(id.rawValue)))
                let cell = try #require(browser.tableView(browser.table, viewFor: column, row: 0) as? NSTableCellView)
                #expect(cell.textField?.stringValue == presentation.text(entry, column: id))
                #expect(cell.textField?.font == presentation.font)
            }
            let tagsColumn = try #require(browser.table.tableColumn(withIdentifier: .init("tags")))
            let tagsCell = try #require(browser.tableView(browser.table, viewFor: tagsColumn, row: 0) as? DetailsTagCell)
            #expect(tagsCell.accessibilityLabel() == "Tags")
            #expect(tagsCell.accessibilityValue() as? String == "Work, Review")
            #expect(tagsCell.subviews.count == 2)
            let tagsGeometry = DetailsTagLayout(tags: entry.tags, font: presentation.font, rowHeight: presentation.rowHeight)
            #expect(presentation.width(entry, column: .tags) == tagsGeometry.width)
            #expect(presentation.width(entry, column: .tags) > presentation.width(of: "Work, Review", column: .tags))
            let hidden = DetailsCellPresentation(font: presentation.font, hidesExtensions: true,
                dateFormatter: presentation.dateFormatter, gitStatuses: [:], iconSize: 100, rowHeight: 34)
            #expect(hidden.text(entry, column: .name) == "File0")
            let raw = ceil(("WW" as NSString).size(withAttributes: [.font: presentation.font]).width)
            #expect(hidden.width(of: "WW", column: .name) == raw + 30 + 24)
            #expect(hidden.width(of: "WW", column: .kind) == raw + 16)
            let large = DetailsCellPresentation(font: .systemFont(ofSize: 28), hidesExtensions: false,
                dateFormatter: presentation.dateFormatter, gitStatuses: [:], iconSize: 24, rowHeight: 30)
            #expect(large.width(of: "WWW", column: .name) > hidden.width(of: "WWW", column: .name))
            let folder = try FileEntry(url: fixture.root)
            #expect(presentation.text(folder, column: .size) == "—")
            let change = GitChange(index: "A", worktree: " ")
            let git = GitSnapshot(root: fixture.root, metadata: fixture.root.appendingPathComponent(".git"),
                branch: "main", author: nil, message: nil, committed: nil, changes: [entry.url.path: change])
            browser.updateGit(git)
            let cached = browser.detailsPresentation()
            #expect(cached.text(entry, column: .git).isEmpty)
            #expect(cached.gitStatuses[entry.url.path]?.title == change.title)
            #expect(cached.gitStatuses[entry.url.path] == git.itemStatus(for: entry.url))
            #expect(cached.width(entry, column: .git) == 32)
            #expect(cached.width(entry, column: .git) < cached.width(of: change.title, column: .git))
        }
    }

    @Test func refreshedSymlinkUsesItsCurrentGitStatusBeforeFitting() async throws {
        try await withDetailsWidthFixture { fixture in
            let first = fixture.root.appendingPathComponent("First.txt")
            let second = fixture.root.appendingPathComponent("Second.txt")
            let link = fixture.root.appendingPathComponent("Link.txt")
            try Data([65]).write(to: first)
            try Data([66]).write(to: second)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
            let browser = FileBrowser()
            browser.home.standardLocations = { [] }
            browser.loadViewIfNeeded()
            defer { browser.suspendFolderSurface() }
            let git = GitSnapshot(root: fixture.root, metadata: fixture.root.appendingPathComponent(".git"),
                branch: "main", author: nil, message: nil, committed: nil,
                changes: [first.path: GitChange(index: "A", worktree: " "),
                          second.path: GitChange(index: " ", worktree: "M")])
            browser.entries = [try FileEntry(url: link)]
            browser.updateGit(git)
            let frozen = browser.detailsPresentation()
            let capturedEntry = browser.entries[0]
            let capturedWidth = { frozen.width(capturedEntry, column: .git) }
            let firstStatus = frozen.gitStatuses[link.path]
            #expect(firstStatus == git.itemStatus(for: link))
            try FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: second)
            #expect(git.itemStatus(for: link) != firstStatus)
            #expect(frozen.gitStatuses[link.path] == firstStatus)
            #expect(capturedWidth() == 32)
            let column = try #require(browser.table.tableColumn(withIdentifier: .init("git")))
            let oldCell = try #require(browser.tableView(browser.table, viewFor: column, row: 0) as? FileCell)
            #expect(oldCell.toolTip == firstStatus?.title)
            browser.entries = [try FileEntry(url: link)]
            browser.updateGit(git)
            let refreshed = browser.detailsPresentation()
            let currentStatus = git.itemStatus(for: link)
            #expect(currentStatus != firstStatus)
            #expect(refreshed.gitStatuses[link.path] == currentStatus)
            let cell = try #require(browser.tableView(browser.table, viewFor: column, row: 0) as? FileCell)
            #expect(cell.textField?.stringValue == "")
            #expect(cell.imageView?.image != nil)
            #expect(cell.toolTip == currentStatus.title)
            #expect(cell.accessibilityValue() as? String == currentStatus.title)
            #expect(frozen.gitStatuses[link.path] == firstStatus)
            #expect(capturedWidth() == 32)
        }
    }

    @Test func fitMeasuresEveryRowYieldsAt128AndSkipsSaturatedColumns() async {
        var counts: [String: Int] = [:]
        var batches: [Int] = []
        var sinceYield = 0
        let fitted = await DetailsColumnFit.measure(rowCount: 300, columns: [.name, .size], headers: ["name": 180, "size": 90],
            isCurrent: { true }, width: { row, id in
                counts[id.rawValue, default: 0] += 1
                sinceYield += 1
                if id == .size { return 10000 }
                return row == 299 ? 650 : 200
            }, yield: {
                batches.append(sinceYield)
                sinceYield = 0
            })
        #expect(fitted == ["name": 650, "size": 800])
        #expect(counts == ["name": 300, "size": 1])
        #expect(batches == [128, 128])
        #expect(sinceYield == 45)
        var measured = 0
        let header = await DetailsColumnFit.measure(rowCount: 2, columns: [.created], headers: ["created": 220],
            isCurrent: { true }, width: { _, _ in measured += 1; return 80 })
        #expect(header == ["created": 220])
        #expect(measured == 2)
        let empty = await DetailsColumnFit.measure(rowCount: 0, columns: [.name], headers: [:],
            isCurrent: { true }, width: { _, _ in Issue.record("Empty listing measured"); return 200 })
        #expect(empty == nil)
        let hidden = await DetailsColumnFit.measure(rowCount: 200, columns: [], headers: [:],
            isCurrent: { true }, width: { _, _ in Issue.record("Hidden column measured"); return 200 })
        #expect(hidden == [:])
    }

    @Test func staleRevisionAndTaskCancellationDiscardRunningMaxima() async {
        var current = true
        var measured = 0
        let stale = await DetailsColumnFit.measure(rowCount: 300, columns: [.name], headers: [:],
            isCurrent: { current }, width: { _, _ in measured += 1; return 310 }, yield: { current = false })
        #expect(stale == nil)
        #expect(measured == 128)
        let task = Task { @MainActor in
            await DetailsColumnFit.measure(rowCount: 300, columns: [.name], headers: [:], isCurrent: { true },
                width: { _, _ in 310 }, yield: { withUnsafeCurrentTask { $0?.cancel() } })
        }
        #expect(await task.value == nil)
    }

    @Test(arguments: [FileBrowser.ViewMode.gallery, .list, .columns])
    func reducedGeometryVisibilityGitAndReorderKeepDesiredDetailsWidths(_ mode: FileBrowser.ViewMode) async throws {
        try await withDetailsWidthFixture { fixture in
            let controller = fixture.window()
            let browser = controller.browser
            browser.acceptDetailsColumns(folder: fixture.root, explicit: nil,
                defaults: ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
            browser.display([], directory: fixture.root)
            browser.acceptDetailsWidths(["name": 410, "tags": 210, "git": 180])
            let git = GitSnapshot(root: fixture.root, metadata: fixture.root.appendingPathComponent(".git"),
                branch: "main", author: nil, message: nil, committed: nil, changes: [:])
            browser.updateGit(git)
            browser.editDetailsColumn(.git, visible: true)
            let name = try #require(browser.table.tableColumn(withIdentifier: .init("name")))
            #expect(browser.table.columnAutoresizingStyle == .noColumnAutoresizing)
            #expect(name.width == 410)
            browser.viewMode = mode
            browser.view.layoutSubtreeIfNeeded()
            #expect(browser.desiredDetailsWidths["name"] == 410)
            #expect(name.maxWidth > 1000)
            if let scroll = browser.table.enclosingScrollView {
                let index = browser.table.tableColumns.firstIndex(of: name)!
                // Full-width tables include native row padding in the rendered column rectangle.
                #expect(browser.table.rect(ofColumn: index).width == max(150, scroll.contentSize.width))
            }
            browser.editDetailsColumn(.tags, visible: false)
            browser.updateGit(nil)
            browser.table.moveColumn(0, toColumn: 2)
            browser.viewMode = .details
            #expect(name.width == 410)
            #expect(name.maxWidth == 1000)
            #expect(name.resizingMask == .userResizingMask)
            #expect(!name.isHidden)
            #expect(browser.desiredDetailsWidths["tags"] == 210)
            #expect(browser.desiredDetailsWidths["git"] == 180)
            #expect(browser.table.tableColumns[2] === name)
            browser.updateGit(git)
            let gitColumn = try #require(browser.table.tableColumn(withIdentifier: .init("git")))
            #expect(!gitColumn.isHidden)
            #expect(gitColumn.width == 180)
        }
    }

    @Test func onlyMatchingNativeTrackingIntentCommitsOneFinalColumn() async throws {
        try await withDetailsWidthFixture { fixture in
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            let folder = try fixture.folder("Manual")
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(finished: true)
            request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            let name = try #require(browser.table.tableColumn(withIdentifier: .init("name")))
            let size = try #require(browser.table.tableColumn(withIdentifier: .init("size")))
            var saves: [[String: CGFloat]] = []
            browser.detailsWidthEditContext = { DetailsWidthEditContext(isCurrent: { true }, save: { saves.append($0) }) }
            name.width = 320
            browser.recordDetailsResize(notifiedID: "name", resizedID: "name", oldWidth: 250)
            browser.endDetailsHeaderTracking()
            #expect(saves.isEmpty)
            browser.beginDetailsHeaderTracking()
            browser.recordDetailsResize(notifiedID: "size", resizedID: "name", oldWidth: 70)
            browser.recordDetailsResize(notifiedID: "name", resizedID: nil, oldWidth: 250)
            browser.endDetailsHeaderTracking()
            #expect(saves.isEmpty)
            browser.beginDetailsHeaderTracking()
            name.width = 370
            size.width = 180
            browser.recordDetailsResize(notifiedID: "name", resizedID: "name", oldWidth: 320)
            name.width = 430
            browser.recordDetailsResize(notifiedID: "name", resizedID: "name", oldWidth: 370)
            browser.endDetailsHeaderTracking()
            browser.endDetailsHeaderTracking()
            #expect(saves == [["name": 430]])
            #expect(browser.desiredDetailsWidths["size"] == 70)
            #expect(size.width == 70)
            browser.beginDetailsHeaderTracking()
            browser.acceptDetailsWidths(["name": 510])
            browser.recordDetailsResize(notifiedID: "name", resizedID: "name", oldWidth: 430)
            browser.endDetailsHeaderTracking()
            #expect(saves.count == 1)
            browser.beginDetailsHeaderTracking()
            browser.viewMode = .gallery
            browser.endDetailsHeaderTracking()
            #expect(saves.count == 1)
        }
    }

    @Test(arguments: [false, true])
    func fitKeepsHiddenWidthsSortSelectionAndSavesOnceWithoutReloading(companion: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Fit")
            let entries = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let request = await source.next()
            await request.deliver(entries, finished: true)
            request.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            browser.editDetailsColumn(.tags, visible: false)
            browser.acceptDetailsWidths(["tags": 260, "created": 270, "git": 280])
            browser.select(urls: [entries[1].url])
            let selection = browser.table.selectedRowIndexes
            let sort = browser.table.sortDescriptors
            let identity = controller.navigationIdentity
            let paneIdentity = controller.companion?.navigationIdentity
            let options = companion ? controller.companion?.options : controller.options
            browser.iconGrouping = .dateCreated
            browser.groupDateUnit = .month
            browser.groupDirection = .descending
            var saves: [[String: CGFloat]] = []
            var selections = 0
            browser.selectionChanged = { _ in selections += 1 }
            let context = DetailsWidthEditContext(isCurrent: { true }, save: { saves.append($0) })
            await browser.fitDetailsColumns(context: context)
            #expect(saves.count == 1)
            #expect(Set(saves[0].keys) == Set(["name", "modified", "kind", "size"]))
            #expect(browser.desiredDetailsWidths["tags"] == 260)
            #expect(browser.desiredDetailsWidths["created"] == 270)
            #expect(browser.desiredDetailsWidths["git"] == 280)
            #expect(browser.table.selectedRowIndexes == selection)
            #expect(browser.table.sortDescriptors == sort)
            #expect(controller.navigationIdentity == identity)
            #expect(controller.companion?.navigationIdentity == paneIdentity)
            #expect((companion ? controller.companion?.options : controller.options) == options)
            #expect(browser.iconGrouping == .dateCreated)
            #expect(browser.groupDateUnit == .month)
            #expect(browser.groupDirection == .descending)
            #expect(selections == 0)
            let presentation = browser.detailsPresentation()
            let required = entries.map { presentation.width(of: presentation.text($0, column: .name), column: .name) }.max()!
            #expect(browser.desiredDetailsWidths["name"]! >= min(1000, required))
        }
    }

    @Test(arguments: ["listing", "font", "visibility", "git", "mode", "manual", "owner"])
    func fitRejectsChangesAtBatchBoundary(_ change: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Stale")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(Array(repeating: rows[0], count: 300), finished: true)
            request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            let captured = try #require(controller.detailsColumnContext())
            var saves = 0
            let context = DetailsWidthEditContext(isCurrent: captured.isCurrent, save: { _ in saves += 1 })
            let before = browser.desiredDetailsWidths
            await browser.fitDetailsColumns(columns: [.name], context: context, yield: {
                switch change {
                case "listing": browser.entries = rows
                case "font":
                    UserDefaults.standard.set(24, forKey: "explorerTextSize")
                    browser.invalidateDetailsSizing()
                case "visibility": browser.editDetailsColumn(.tags, visible: false)
                case "git":
                    browser.updateGit(GitSnapshot(root: fixture.root, metadata: fixture.root.appendingPathComponent(".git"),
                        branch: "main", author: nil, message: nil, committed: nil, changes: [:]))
                case "mode": browser.viewMode = .gallery
                case "manual":
                    do { try resizeDetailsColumn(browser, "name", to: 390) }
                    catch { Issue.record(error) }
                default: controller.showHome()
                }
            })
            #expect(saves == 0)
            if change == "manual" { #expect(browser.desiredDetailsWidths["name"] == 390) }
            else { #expect(browser.desiredDetailsWidths == before) }
        }
    }

    @Test func dividerFitUsesBoundedMeasurementAfterTrackingAndStaleOwnerIsRejected() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Divider")
            let entries = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(entries, finished: true)
            request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            let name = try #require(browser.table.tableColumn(withIdentifier: .init("name")))
            let index = try #require(browser.table.tableColumns.firstIndex(of: name))
            var saves: [[String: CGFloat]] = []
            browser.detailsWidthEditContext = { DetailsWidthEditContext(isCurrent: { true }, save: { saves.append($0) }) }
            browser.beginDetailsHeaderTracking()
            #expect(browser.tableView(browser.table, sizeToFitWidthOfColumn: index) == name.width)
            #expect(saves.isEmpty)
            browser.endDetailsHeaderTracking()
            let fit = browser.detailsFitTask
            await fit?.value
            #expect(saves.count == 1)
            #expect(Set(saves[0].keys) == Set(["name"]))
            let context = try #require(controller.detailsColumnContext())
            controller.showHome()
            #expect(!context.isCurrent())
            await browser.fitDetailsColumns(context: context)
            #expect(saves.count == 1)
        }
    }

    @Test(arguments: [false, true])
    func fitMenuTargetsOriginWhileOppositePaneIsActive(companion: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let a = fixture.root.appendingPathComponent("Primary")
            let b = fixture.root.appendingPathComponent("Secondary")
            let aRows = try fixture.entries(in: a)
            let bRows = try fixture.entries(in: b)
            let primary = fixture.listing()
            let secondary = fixture.listing()
            let controller = fixture.window(listing: primary)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            controller.navigate(a)
            controller.openCompanion(.folder(b), readDirectory: secondary.operation)
            controller.companion?.address.readFolders = { _, _ in [] }
            let first = await primary.next()
            let second = await secondary.next()
            await first.deliver(aRows, finished: true)
            await second.deliver(bRows, finished: true)
            first.finish()
            second.finish()
            await controller.listingTask?.value
            await controller.companion?.task?.value
            let pane = try #require(controller.companion)
            let owner = companion ? pane.browser : controller.browser
            let other = companion ? controller.browser : pane.browser
            let before = other.desiredDetailsWidths
            controller.secondaryIsActive = !companion
            let menu = try #require(controller.detailsColumnMenu(for: companion ? pane : nil))
            let item = try #require(menu.items.first { $0.title == "All Columns to Fit" })
            let action = try #require(item.action)
            NSApp.sendAction(action, to: item.target, from: item)
            let task = owner.detailsFitTask
            await task?.value
            #expect(other.desiredDetailsWidths == before)
            #expect(owner.desiredDetailsWidths["name"] != 250)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(settings.detailsColumnWidths(for: companion ? b : a)["name"] == owner.desiredDetailsWidths["name"])
            #expect(settings.detailsColumnWidths(for: companion ? a : b).isEmpty)
        }
    }

    @Test(arguments: ["mode", "navigation", "home", "scope"])
    func capturedMenuAndManualContextRejectOwnerChanges(_ change: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Origin")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(rows, finished: true)
            request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            let context = try #require(controller.detailsColumnContext())
            let menu = try #require(controller.detailsColumnMenu())
            let item = try #require(menu.items.first { $0.title == "All Columns to Fit" })
            let action = try #require(item.action)
            switch change {
            case "mode": browser.viewMode = .gallery; browser.viewMode = .details
            case "navigation": controller.navigate(try fixture.folder("Pending"))
            case "home": controller.showHome()
            default:
                let scope = try ScopedTagLocation(tag: "Work", roots: [folder])
                controller.navigate(.scopedTag(scope))
            }
            #expect(!context.isCurrent())
            NSApp.sendAction(action, to: item.target, from: item)
            #expect(browser.detailsFitTask == nil)
        }
    }
}
}
