import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

extension AppKitWindowTests {
@Test @MainActor func nativeHistoryMenusKeepItemsStableDuringAccessibilityUpdates() throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let delegate = ExplorerApp()
    application.delegate = delegate
    defer {
        defer { withExtendedLifetime(delegate) {} }
        application.delegate = previousDelegate
    }
    let address = AddressBar(frame: .zero)
    var history = NavigationHistory()
    history.visit(URL(fileURLWithPath: "/a"))
    history.visit(URL(fileURLWithPath: "/b"))
    history.visit(URL(fileURLWithPath: "/a"))
    address.updateNavigation(history)

    let menu = address.historyMenu(in: .back)
    let items = menu.items
    address.updateNavigation(history)
    let queriedAgain = address.historyMenu(in: .back)
    #expect(menu === queriedAgain)
    #expect(zip(items, queriedAgain.items).allSatisfy { $0 === $1 })
    #expect(menu.items.map(\.title) == ["b", "a", "Home"])
    #expect(menu !== address.historyMenu(in: .forward))

    var selection: (NavigationHistory, NavigationHistory.Direction, Int)?
    address.jumpHistory = { selection = ($0, $1, $2) }
    menu.performActionForItem(at: 2)
    #expect(selection?.0 == history)
    #expect(selection?.1 == .back)
    #expect(selection?.2 == 3)

    let stale = try #require(menu.items.first)
    selection = nil
    history.visit(URL(fileURLWithPath: "/c"))
    address.updateNavigation(history)
    application.sendAction(try #require(stale.action), to: stale.target, from: stale)
    #expect(selection == nil)
}

@Test @MainActor func nativeHistoryMenusDispatchToTheirOwnPane() {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let delegate = ExplorerApp()
    application.delegate = delegate
    defer {
        defer { withExtendedLifetime(delegate) {} }
        application.delegate = previousDelegate
    }
    let primary = AddressBar(frame: .zero)
    let secondary = AddressBar(frame: .zero)
    var primaryHistory = NavigationHistory()
    primaryHistory.visit(URL(fileURLWithPath: "/primary"))
    var secondaryHistory = NavigationHistory(initialLocation: .folder(URL(fileURLWithPath: "/secondary")))
    secondaryHistory.visit(URL(fileURLWithPath: "/secondary/child"))
    secondaryHistory.goBack()
    primary.updateNavigation(primaryHistory)
    secondary.updateNavigation(secondaryHistory)
    var primarySelections = 0
    var secondarySelections = 0
    primary.jumpHistory = { _, _, _ in primarySelections += 1 }
    secondary.jumpHistory = { _, _, _ in secondarySelections += 1 }

    let firstMenu = primary.historyMenu(in: .back)
    let secondMenu = secondary.historyMenu(in: .forward)
    #expect(firstMenu !== secondMenu)
    #expect(firstMenu.items.map(\.title) == ["Home"])
    #expect(secondMenu.items.map(\.title) == ["child"])
    secondMenu.performActionForItem(at: 0)
    #expect(primarySelections == 0)
    #expect(secondarySelections == 1)
    firstMenu.performActionForItem(at: 0)
    #expect(primarySelections == 1)
    #expect(secondarySelections == 1)
}
}
