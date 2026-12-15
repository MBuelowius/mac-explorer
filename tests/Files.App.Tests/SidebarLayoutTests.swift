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

    // As upstream, a click on an empty section header neither navigates nor selects it.
    @Test func clickingAnEmptySectionInvokesNothing() {
        let section = Row("Network", children: [])
        let sidebar = SidebarView(innerContent: NSView())
        var invoked = false
        sidebar.itemInvoked = { _ in invoked = true }
        sidebar.menuItemsSource = [section]
        sidebar.invoke(row: 0, event: nil)
        #expect(!invoked && sidebar.selectedItem == nil)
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
