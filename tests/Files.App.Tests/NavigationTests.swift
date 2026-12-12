// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@Suite
@MainActor
struct NavigationTests {
    @Test
    func backForwardAndUpMaintainNavigationHistory() throws {
        var history = NavigationHistory("Home")
        history.navigate(to: "/Users/Shared")
        history.navigate(to: "/Users/Shared/Projects")
        history.goBack()
        #expect(history.current == "/Users/Shared")
        history.goForward()
        #expect(history.current == "/Users/Shared/Projects")

        let parent = try #require(URL(fileURLWithPath: history.current).navigationParent)
        history.goBack()
        history.navigate(to: try #require(parent.navigationParent).path)
        #expect(history.current == "/Users")
        #expect(history.forwardStack.isEmpty)
        history.goBack()
        #expect(history.current == "/Users/Shared")
        #expect(URL(fileURLWithPath: "/").navigationParent == nil)
    }

    @Test
    func omnibarBreadcrumbsPreserveRootAndCumulativeMacPaths() {
        let items = NavigationToolbarViewModel.pathBoxItems(for: "/Users/Shared/Project Files/../Résumé/")
        #expect(items.compactMap(\.title) == ["/", "Users", "Shared", "Résumé"])
        #expect(items.compactMap(\.path) == ["/", "/Users", "/Users/Shared", "/Users/Shared/Résumé"])
        #expect(NavigationToolbarViewModel.pathBoxItems(for: "Home").first?.isChevronVisible == false)
    }
}
