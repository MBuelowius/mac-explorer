// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Testing
@testable import FilesAppControls

@MainActor
struct SidebarLayoutTests {
    private final class Row: ISidebarItemPresentationModel {
        let text: String
        var children: [any ISidebarItemModel]?
        var isExpanded = false
        init(_ text: String, children: [any ISidebarItemModel]? = nil) {
            self.text = text
            self.children = children
        }
    }

    // Section headers are source-list group rows; the compact pane keeps them as icon rows that open a menu.
    @Test func sectionHeadersAreGroupRowsOnlyWhenExpanded() {
        let home = Row("Home")
        let section = Row("Drives", children: [Row("Disk")])
        let sidebar = SidebarView(innerContent: NSView())
        let outline = NSOutlineView()
        #expect(sidebar.outlineView(outline, isGroupItem: section))
        #expect(!sidebar.outlineView(outline, isGroupItem: home))
        sidebar.displayMode = .compact
        #expect(!sidebar.outlineView(outline, isGroupItem: section))
    }

    // Issue #17: reloadItem re-posted did-expand and the handler recursed until the stack overflowed.
    @Test func expandingASectionDoesNotRecurse() {
        let section = Row("Drives", children: [Row("Disk")])
        let sidebar = SidebarView(innerContent: NSView())
        sidebar.menuItemsSource = [section]
        sidebar.invoke(row: 0, event: nil)
        #expect(section.isExpanded)
    }

    // NSOutlineView refuses collapseItem when shouldShowOutlineCellForItem returns false.
    @Test func clickingAnExpandedSectionCollapsesIt() {
        let section = Row("Pinned", children: [Row("Desktop")])
        section.isExpanded = true
        let sidebar = SidebarView(innerContent: NSView())
        sidebar.menuItemsSource = [section]
        sidebar.invoke(row: 0, event: nil)
        #expect(!section.isExpanded)
    }
}
