// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Foundation
import Testing
@testable import FilesApp

struct LayoutTests {
    @Test func tabsShareTheStripWithinTabViewLimits() {
        #expect(TabBar.equalTabWidth(available: 1000, count: 1) == 240)
        #expect(TabBar.equalTabWidth(available: 1000, count: 6) == 166)
        #expect(TabBar.equalTabWidth(available: 1000, count: 12) == 100)
        #expect(TabBar.equalTabWidth(available: 0, count: 0) == 240)
        // Dividers hide on the selected and hovered tabs and on the tab to their left.
        #expect((0..<5).filter { TabBar.showsSeparator(at: $0, selected: 2, hovered: 4) } == [0])
        #expect((0..<3).filter { TabBar.showsSeparator(at: $0, selected: nil, hovered: nil) } == [0, 1, 2])
    }

    @Test func tabDropsInsertUnderThePointerAndTearOffOnlyWhenDraggedFarOrLong() {
        let edges: [CGFloat] = [100, 200, 300]
        #expect([-5, 0, 99, 100, 250, 300, 900].map { TabBar.dropIndex(at: $0, tabMaxX: edges) } == [0, 0, 0, 1, 2, 3, 3])
        #expect(TabBar.dropIndex(at: 10, tabMaxX: []) == 0)
        #expect(!TabBar.tearsOff(tabCount: 1, distance: 500, duration: 5))
        #expect(!TabBar.tearsOff(tabCount: 2, distance: 99, duration: 0.9))
        #expect(TabBar.tearsOff(tabCount: 2, distance: 100, duration: 0.1))
        #expect(TabBar.tearsOff(tabCount: 2, distance: 10, duration: 1))
    }

    @Test func rectangleSelectionAppliesModifiersToTheInitialSelection() {
        let previous: Set<String> = ["One", "Two"]
        let intersecting: Set<String> = ["Two", "Three"]
        #expect(ExtendPreviousItemSelectionStrategy().selection(previous: previous, intersecting: intersecting) == ["One", "Two", "Three"])
        #expect(InvertPreviousItemSelectionStrategy().selection(previous: previous, intersecting: intersecting) == ["One", "Three"])
        #expect(IgnorePreviousItemSelectionStrategy().selection(previous: previous, intersecting: intersecting) == intersecting)
        #expect(InvertPreviousItemSelectionStrategy().selection(previous: previous, intersecting: []) == previous)
    }

    @MainActor
    @Test func detailsColumnsHonorStoredOrderVisibilityAndLocation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = ioc.getRequiredService(ILayoutSettingsService.self)
        let ids = DetailsLayoutColumnIds.self
        settings.columnOrder = [ids.icon, ids.name, ids.size, ids.dateModified, ids.size, "Unsupported"]
        settings.showDateColumn = false
        settings.showDateCreatedColumn = true
        let visible = DetailsLayoutPage.columnDefinitions(columns: FolderViewSettings(settings: settings, path: nil).columns, pageType: .folder).map(\.id)
        #expect(visible.first == ids.icon)
        #expect(visible.contains(ids.name))
        #expect(visible.filter { $0 == ids.size }.count == 1)
        #expect(visible.contains(ids.dateCreated))
        #expect(!visible.contains(ids.dateModified))
        #expect(!visible.contains(ids.path))
        #expect(DetailsLayoutPage.columnDefinitions(columns: FolderViewSettings(settings: settings, path: nil).columns, pageType: .searchResults).contains { $0.id == ids.path })
    }

    @MainActor
    @Test func columnChainResolvesSymlinkedAncestors() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("real/a"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: root.appendingPathComponent("real"))
        // The temporary directory sits under /var, itself a symlink to /private/var, like /tmp.
        let chain = ColumnsLayoutPage.pathChain(for: root.appendingPathComponent("link/a").path, roots: [], existingRoot: nil)
        #expect(chain.prefix(2) == ["/", "/private"])
        #expect(chain.last?.hasSuffix("/real/a") == true)
        #expect(chain.allSatisfy { !$0.contains("/link") })
    }

    @MainActor
    @Test func dragWritesFileURLsOnlyForRealPaths() {
        let file = ListedItem()
        file.itemPath = "/tmp/Report.txt"
        #expect((BaseLayoutPage.pasteboardWriter(for: file) as? URL)?.path == "/tmp/Report.txt")
        for path in [nil, "Home", "relative/file"] {
            let pseudo = ListedItem()
            pseudo.itemPath = path
            #expect(BaseLayoutPage.pasteboardWriter(for: pseudo) == nil)
        }
        #expect(BaseLayoutPage.pasteboardWriter(for: nil) == nil)
    }

    @Test func gridTileUsesFinderIconViewSpacing() {
        func metrics(_ size: GridViewSizeKind, icon: CGFloat, available: CGFloat = 1000) -> (icon: CGFloat, box: CGFloat, width: CGFloat, height: CGFloat) {
            GridLayoutPage.gridItemMetrics(itemWidth: LayoutSizeKindHelper.getGridViewItemWidth(size), iconSize: icon, available: available)
        }
        #expect(metrics(.small, icon: 96).icon == 56)
        let large = metrics(.large, icon: 128)
        #expect(large.icon == 128 && large.box == 136 && large.width == 220 && large.height == 186)
        #expect(metrics(.extraLarge, icon: 256).icon == 256)
        #expect(Set([GridViewSizeKind.five, .six, .seven, .large].map { metrics($0, icon: 128).width }).count == 4)
        #expect(metrics(.large, icon: 128, available: 100).icon == 56)
        #expect(metrics(.large, icon: 128, available: 1).icon == 16)
    }

    @MainActor
    @Test func rowHeightsFollowSizeSettingAndRowSizeStyle() {
        #expect(LayoutSizeKindHelper.rowHeight(DetailsViewSizeKind.compact.rawValue, style: .medium) == 20)
        #expect(LayoutSizeKindHelper.rowHeight(DetailsViewSizeKind.small.rawValue, style: .medium) == 24)
        #expect(LayoutSizeKindHelper.rowHeight(DetailsViewSizeKind.extraLarge.rawValue, style: .medium) == 40)
        #expect(LayoutSizeKindHelper.rowHeight(DetailsViewSizeKind.compact.rawValue, style: .small) == 18)
        #expect(LayoutSizeKindHelper.rowHeight(DetailsViewSizeKind.extraLarge.rawValue, style: .large) == 48)
    }

    @Test func iconsBelowUpstreamThumbnailSizeSkipThumbnails() {
        #expect(!FileIcon.loadsThumbnail(size: 32))
        #expect(FileIcon.loadsThumbnail(size: 48))
    }

    @MainActor
    @Test func detailsHeaderTextStartsAtTheCellTextInset() {
        let bounds = NSRect(x: 100, y: 0, width: 200, height: 40)
        #expect(DataGridHeaderCell(textCell: "Name").titleRect(forBounds: bounds).minX == 100 + DataGridHeaderCell.textInset - 4)
    }
}
