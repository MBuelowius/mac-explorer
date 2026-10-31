import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
func withGlobalDetailsWidthFixture(_ body: @MainActor (DetailsWidthFixture) async throws -> Void) async throws {
    let keys = [DetailsSizingColumn.defaultsKey, "automaticallyFitsDetailsColumns"]
    let previous = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
    UserDefaults.standard.removeObject(forKey: DetailsSizingColumn.defaultsKey)
    UserDefaults.standard.set(false, forKey: "automaticallyFitsDetailsColumns")
    defer { for (key, value) in previous { UserDefaults.standard.set(value, forKey: key) } }
    try await withDetailsWidthFixture(body)
}

extension AppKitWindowTests {
@Suite @MainActor
struct GlobalDetailsWidthDefaultsTests {
    @Test func optionalDefaultsValidateKnownIDsAndPromotionPreservesHiddenAndUnknownFields() async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(settings.defaultDetailsColumnWidths == DetailsSizingColumn.defaults)
            let malformed: [String: Any] = ["name": true, "modified": "300", "created": -1, "kind": 0,
                "size": 1, "tags": 9000, "future": ["unit": "opaque"]]
            fixture.defaults.set(malformed, forKey: DetailsSizingColumn.defaultsKey)
            #expect(settings.defaultDetailsColumnWidths == DetailsSizingColumn.defaults.merging(["size": 70, "tags": 800]) { _, width in width })
            #expect(DetailsSizingColumn.decode(["name": Double.nan, "size": Double.infinity, "git": false]).isEmpty)
            let visibility = settings.defaultDetailsColumns.merging(["tags": false, "git": true]) { _, value in value }
            let changed = settings.promoteDetailsDefaults(visibility: visibility,
                widths: ["name": 420, "modified": 310, "created": 210, "kind": .nan, "size": 170, "tags": 180, "git": 240, "future": 800], gitStatusAvailable: true)
            let saved = try #require(fixture.defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey))
            #expect(saved["created"] as? Int == -1)
            #expect(saved["tags"] as? Int == 9000)
            #expect(saved["kind"] as? Int == 0)
            #expect((saved["future"] as? [String: String]) == ["unit": "opaque"])
            #expect(settings.defaultDetailsColumnWidths["name"] == 420)
            #expect(settings.defaultDetailsColumnWidths["git"] == 240)
            #expect(Set(changed) == Set(["column.tags", DetailsSizingColumn.defaultsKey]))
            #expect(settings.promoteDetailsDefaults(visibility: visibility,
                widths: ["name": 420, "modified": 310, "size": 170, "git": 240], gitStatusAvailable: true).isEmpty)
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.details, .gallery, .list, .columns], [false, true])
    func headerPromotionCapturesDesiredWidthsAndVisibilityDespiteProjection(mode: FileBrowser.ViewMode, companion: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Origin")
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let request = await source.next()
            await request.deliver(finished: true)
            request.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            let owner = try #require(companion ? controller.companion?.browser : controller.browser)
            let widths: [String: CGFloat] = ["name": 410, "modified": 220, "created": 230, "kind": 240, "size": 250, "tags": 260, "git": 270]
            owner.acceptDetailsWidths(widths)
            owner.editDetailsColumn(.tags, visible: false)
            owner.editDetailsColumn(.git, visible: true)
            owner.updateGit(nil)
            owner.viewMode = mode
            let previousWidths: [String: Any] = ["created": 177, "tags": 188, "future": "retained"]
            fixture.defaults.set(previousWidths, forKey: DetailsSizingColumn.defaultsKey)
            let name = try #require(owner.table.tableColumn(withIdentifier: .init("name")))
            name.width = 777
            let order = owner.table.tableColumns.map(\.identifier)
            controller.secondaryIsActive = !companion
            let menu = try #require(controller.detailsColumnMenu(for: companion ? controller.companion : nil))
            let item = try #require(menu.items.first { $0.title == "Set Current Columns as Default" })
            owner.acceptDetailsWidths(["name": 610, "git": 470])
            owner.editDetailsColumn(.git, visible: false)
            let action = try #require(item.action)
            NSApp.sendAction(action, to: item.target, from: item)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(settings.defaultDetailsColumnWidths == widths.merging(["created": 177, "tags": 188, "path": 200, "git": 110, "gitAuthorDetails": 200, "gitDateDetails": 200, "gitMessageDetails": 200, "gitSHADetails": 200]) { _, width in width })
            #expect(settings.defaultDetailsColumns["git"] == true)
            #expect(settings.defaultDetailsColumns["tags"] == false)
            #expect(fixture.defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey)?["future"] as? String == "retained")
            #expect(owner.table.tableColumns.map(\.identifier) == order)
            #expect(owner.desiredDetailsWidths["name"] == 610)
            #expect(owner.viewMode == mode)
            #expect(fixture.record(folder)["detailsColumnWidths"] == nil)
        }
    }

    @Test func widthKeyUpdatesEveryInheritingPaneWithoutResettingExplicitChoicesOrOtherState() async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Shared")
            let rows = try fixture.entries(in: folder)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 333], folder: folder)
            var controllers: [ExplorerWindow] = []
            var browsers: [FileBrowser] = []
            for _ in 0..<2 {
                let primary = fixture.listing()
                let secondary = fixture.listing()
                let controller = fixture.window(listing: primary)
                controller.navigate(folder)
                controller.openCompanion(.folder(folder), readDirectory: secondary.operation)
                let pane = try #require(controller.companion)
                pane.address.readFolders = { _, _ in [] }
                let first = await primary.next()
                let second = await secondary.next()
                await first.deliver(rows, finished: true)
                await second.deliver(rows, finished: true)
                first.finish()
                second.finish()
                await controller.listingTask?.value
                await pane.task?.value
                controllers.append(controller)
                browsers += [controller.browser, pane.browser]
            }
            for (index, browser) in browsers.enumerated() {
                try resizeDetailsColumn(browser, "kind", to: CGFloat(201 + index))
                browser.select(urls: [rows[index % rows.count].url])
            }
            try resizeDetailsColumn(browsers[0], "tags", to: 100)
            let selections = browsers.map { $0.table.selectedRowIndexes }
            let sorts = browsers.map { $0.table.sortDescriptors }
            let options = controllers.map(\.options)
            let primaryIDs = controllers.map(\.navigationIdentity)
            let secondaryIDs = controllers.compactMap { $0.companion?.navigationIdentity }
            let record = fixture.record(folder) as NSDictionary
            fixture.defaults.set("icons", forKey: "defaultViewMode")
            fixture.defaults.set("size", forKey: "defaultSortField")
            fixture.defaults.set("kind", forKey: "defaultIconGrouping")
            fixture.defaults.set(96, forKey: "explorerIconSize")
            fixture.defaults.set(["name": 700, "kind": 500, "tags": 220, "size": 200], forKey: DetailsSizingColumn.defaultsKey)
            fixture.application.applySettings(settings, changedKey: DetailsSizingColumn.defaultsKey)
            for (index, browser) in browsers.enumerated() {
                #expect(browser.desiredDetailsWidths["name"] == 333)
                #expect(browser.desiredDetailsWidths["kind"] == CGFloat(201 + index))
                #expect(browser.desiredDetailsWidths["tags"] == (index == 0 ? 100 : 220))
                #expect(browser.desiredDetailsWidths["size"] == 200)
                #expect(browser.entries == rows)
                #expect(browser.viewMode == .details && browser.iconGrouping == .none && browser.iconSize == 48)
            }
            #expect(browsers.map { $0.table.selectedRowIndexes } == selections)
            #expect(browsers.map { $0.table.sortDescriptors } == sorts)
            #expect(controllers.map(\.options) == options)
            #expect(controllers.map(\.navigationIdentity) == primaryIDs)
            #expect(controllers.compactMap { $0.companion?.navigationIdentity } == secondaryIDs)
            #expect(record.isEqual(to: fixture.record(folder)))
            let widths = try #require(fixture.record(folder)["detailsColumnWidths"] as? [String: Any]) as NSDictionary
            controllers[0].rememberFolderLayout()
            settings.saveGrouping(from: browsers[1], folder: folder)
            #expect(widths.isEqual(fixture.record(folder)["detailsColumnWidths"]))
        }
    }

    @Test(arguments: [false, true], [false, true])
    func latestDefaultsAndSparseRecordResolveOnFirstAcceptanceIncludingSavedTabAndEmptyPane(companion: Bool, rememberAtAcceptance: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Restored")
            let source = fixture.listing()
            fixture.defaults.set(["name": 310, "size": 110], forKey: DetailsSizingColumn.defaultsKey)
            let saved = SavedTab(path: folder.path, options: BrowseOptions(), icons: false)
            let controller = fixture.window(saved: companion ? nil : saved, listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let request = await source.next()
            #expect(browser.acceptedColumnFolder == nil)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["size": 170], folder: folder)
            fixture.defaults.set(rememberAtAcceptance, forKey: "rememberFolderLayout")
            fixture.defaults.set(["name": 430, "kind": 190, "size": 210], forKey: DetailsSizingColumn.defaultsKey)
            await request.deliver()
            #expect(browser.acceptedColumnFolder == folder)
            #expect(browser.desiredDetailsWidths["name"] == 430)
            #expect(browser.desiredDetailsWidths["size"] == (rememberAtAcceptance ? 170 : 210))
            #expect(browser.desiredDetailsWidths["kind"] == 190)
            #expect(browser.explicitDetailsWidthIDs == (rememberAtAcceptance ? Set(["size"]) : []))
            try resizeDetailsColumn(browser, "name", to: 530)
            settings.saveDetailsColumnWidths(["size": 270], folder: folder)
            fixture.defaults.set(["name": 630, "kind": 290], forKey: DetailsSizingColumn.defaultsKey)
            await request.deliver(finished: true)
            request.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths["name"] == 530)
            #expect(browser.desiredDetailsWidths["size"] == (rememberAtAcceptance ? 170 : 210))
            #expect(browser.desiredDetailsWidths["kind"] == 190)
        }
    }

    @Test(arguments: [false, true])
    func rememberOffIgnoresRecordsKeepsTransientChoicesUntilAcceptedDepartureAndReopen(companion: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = try fixture.folder("A")
            let destination = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set(["name": 310, "size": 120], forKey: DetailsSizingColumn.defaultsKey)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 410, "size": 180], folder: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            try resizeDetailsColumn(browser, "name", to: 510)
            let saved = fixture.record(folder) as NSDictionary
            fixture.defaults.set(false, forKey: "rememberFolderLayout")
            settings.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            #expect(browser.desiredDetailsWidths["name"] == 310)
            #expect(browser.desiredDetailsWidths["size"] == 120)
            #expect(browser.explicitDetailsWidthIDs.isEmpty)
            try resizeDetailsColumn(browser, "name", to: 550)
            try resizeDetailsColumn(browser, "size", to: 280)
            fixture.defaults.set(["name": 610, "size": 320, "kind": 220], forKey: DetailsSizingColumn.defaultsKey)
            fixture.application.applySettings(settings, changedKey: DetailsSizingColumn.defaultsKey)
            #expect(browser.desiredDetailsWidths["name"] == 550)
            #expect(browser.desiredDetailsWidths["size"] == 280)
            #expect(browser.desiredDetailsWidths["kind"] == 220)
            #expect(saved.isEqual(to: fixture.record(folder)))
            if companion { controller.companion?.navigate(folder, refresh: true) } else { controller.navigate(folder, refresh: true) }
            let refresh = await source.next()
            await refresh.deliver(finished: true)
            refresh.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths["size"] == 280)
            if companion { controller.companion?.navigate(destination) } else { controller.navigate(destination) }
            let pending = await source.next()
            #expect(browser.desiredDetailsWidths["name"] == 550)
            await pending.deliver(finished: true)
            pending.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths == settings.defaultDetailsColumnWidths)
            if companion { controller.companion?.navigate(folder) } else { controller.navigate(folder) }
            let reopened = await source.next()
            await reopened.deliver(finished: true)
            reopened.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths == settings.defaultDetailsColumnWidths)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            settings.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            #expect(browser.desiredDetailsWidths["name"] == 510)
            #expect(browser.desiredDetailsWidths["size"] == 180)
            #expect(saved.isEqual(to: fixture.record(folder)))
        }
    }

    @Test(arguments: ["mode", "navigation", "home", "replacement", "closed"])
    func staleDefaultMenusWriteNeitherVisibilityNorWidths(_ change: String) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Origin")
            let source = fixture.listing()
            let controller = fixture.window(listing: change == "replacement" ? nil : source)
            if change == "replacement" { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.navigate(folder) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            if change == "replacement" { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            let owner = controller.companion?.browser ?? controller.browser
            owner.acceptDetailsWidths(["name": 510])
            owner.editDetailsColumn(.created, visible: true)
            let menu = try #require(controller.detailsColumnMenu(for: controller.companion))
            let item = try #require(menu.items.first { $0.title == "Set Current Columns as Default" })
            switch change {
            case "mode": owner.viewMode = .gallery; owner.viewMode = .details
            case "navigation": controller.navigate(try fixture.folder("Pending"))
            case "home": controller.showHome()
            case "replacement":
                controller.openCompanion(.folder(folder), readDirectory: source.operation)
                controller.companion?.address.readFolders = { _, _ in [] }
            default: controller.close()
            }
            let before = fixture.defaults.dictionaryRepresentation() as NSDictionary
            let action = try #require(item.action)
            NSApp.sendAction(action, to: item.target, from: item)
            #expect(before.isEqual(to: fixture.defaults.dictionaryRepresentation()))
        }
    }

    @Test(arguments: [false, true])
    func failedCancelledAndSupersededDestinationsKeepAcceptedWidthsAndInheritance(companion: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            let c = try fixture.folder("C")
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(a), readDirectory: source.operation) }
            else { controller.navigate(a) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            try resizeDetailsColumn(browser, "name", to: 510)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let failed = await source.next()
            let failureTask = companion ? controller.companion?.task : controller.listingTask
            failed.finish(CocoaError(.fileReadNoPermission))
            await failureTask?.value
            #expect(browser.acceptedColumnFolder == a)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let cancelled = await source.next()
            let cancelledTask = companion ? controller.companion?.task : controller.listingTask
            cancelledTask?.cancel()
            await cancelled.deliver(finished: true)
            cancelled.finish(CancellationError())
            await cancelledTask?.value
            #expect(browser.acceptedColumnFolder == a)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let superseded = await source.next()
            let oldTask = companion ? controller.companion?.task : controller.listingTask
            if companion { controller.companion?.navigate(c) } else { controller.navigate(c) }
            let latest = await source.next()
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            fixture.defaults.set(["name": 610, "size": 220], forKey: DetailsSizingColumn.defaultsKey)
            fixture.application.applySettings(settings, changedKey: DetailsSizingColumn.defaultsKey)
            await superseded.deliver(finished: true)
            #expect(browser.acceptedColumnFolder == a)
            #expect(browser.desiredDetailsWidths["name"] == 510)
            #expect(browser.desiredDetailsWidths["size"] == 220)
            await latest.deliver(finished: true)
            latest.finish()
            superseded.finish()
            await oldTask?.value
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.acceptedColumnFolder == c)
            #expect(browser.desiredDetailsWidths == settings.defaultDetailsColumnWidths)
            #expect(browser.explicitDetailsWidthIDs.isEmpty)
        }
    }

    @Test func widthBroadcastDuringHeaderTrackingPreservesDragAndAppliesOtherInheritedIDs() async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Tracking")
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(finished: true)
            request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            let column = try #require(browser.table.tableColumn(withIdentifier: .init("name")))
            browser.beginDetailsHeaderTracking()
            let oldWidth = column.width
            column.width = 510
            browser.recordDetailsResize(notifiedID: "name", resizedID: "name", oldWidth: oldWidth)
            fixture.defaults.set(["name": 610, "size": 220], forKey: DetailsSizingColumn.defaultsKey)
            fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DetailsSizingColumn.defaultsKey)
            #expect(column.width == 510)
            #expect(browser.desiredDetailsWidths["size"] == 220)
            browser.endDetailsHeaderTracking()
            #expect(browser.desiredDetailsWidths["name"] == 510)
            #expect(browser.explicitDetailsWidthIDs == Set(["name"]))
            #expect(fixture.record(folder)["detailsColumnWidths"] == nil)
        }
    }

    @Test(arguments: [false, true])
    func inheritedWidthChangesInvalidateOnlyFitsThatMeasureThatColumn(relevant: Bool) async throws {
        try await withGlobalDetailsWidthFixture { fixture in
            let folder = fixture.root.appendingPathComponent("Fit")
            let rows = try fixture.entries(in: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let initial = await source.next()
            await initial.deliver(Array(repeating: rows[0], count: 300), finished: true)
            initial.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            let context = try #require(controller.detailsColumnContext())
            var yields = 0
            await browser.fitDetailsColumns(columns: [.name], context: context, yield: {
                yields += 1
                let key = relevant ? "name" : "git"
                fixture.defaults.set([key: 610], forKey: DetailsSizingColumn.defaultsKey)
                fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DetailsSizingColumn.defaultsKey)
            })
            #expect(yields > 0)
            if relevant {
                #expect(browser.desiredDetailsWidths["name"] == 610)
                #expect(!browser.explicitDetailsWidthIDs.contains("name"))
            } else {
                #expect(browser.desiredDetailsWidths["name"] != 250)
                #expect(browser.explicitDetailsWidthIDs.contains("name"))
                #expect(browser.desiredDetailsWidths["git"] == 610)
                let fitted = browser.desiredDetailsWidths["name"]
                fixture.defaults.set(["name": 710, "git": 710], forKey: DetailsSizingColumn.defaultsKey)
                fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DetailsSizingColumn.defaultsKey)
                #expect(browser.desiredDetailsWidths["name"] == fitted)
                #expect(browser.desiredDetailsWidths["git"] == 710)
            }
            #expect(!browser.detailsAutoFit.isPending)
        }
    }
}
}
