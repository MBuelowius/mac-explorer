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

    @Test func rowsShareOneColumnGrid() {
        let header = SidebarItemLayout(depth: 0, isGroupHeader: true, supportsExpansion: true)
        let home = SidebarItemLayout(depth: 0, isGroupHeader: false, supportsExpansion: true)
        let child = SidebarItemLayout(depth: 1, isGroupHeader: false, supportsExpansion: true)
        #expect(header.chevronX == 8 && header.iconX == 28 && header.textX == 52)
        #expect(home.iconX == header.iconX && home.textX == 56)
        #expect(child.chevronX == 24 && child.iconX == 44 && child.textX == 72)
        let flat = SidebarItemLayout(depth: 0, isGroupHeader: false, supportsExpansion: false)
        #expect(flat.chevronX == nil && flat.iconX == 16)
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
