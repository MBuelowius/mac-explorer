import Foundation
import Testing
@testable import ExplorerCore

@Test func seededHistoryNormalizesItsFolderWithoutInventingPriorVisits() {
    var history = NavigationHistory(initialLocation: .folder(URL(fileURLWithPath: "/a/old/../folder")))
    #expect(history.current?.path == "/a/folder")
    #expect(history.entries(in: .back).isEmpty)
    #expect(history.entries(in: .forward).isEmpty)
    #expect(!history.canGoBack)
    #expect(!history.canGoForward)

    history.visit(URL(fileURLWithPath: "/b"))
    #expect(history.entries(in: .back).map(\.location) == [.folder(URL(fileURLWithPath: "/a/folder"))])
    let returned = history.go(.back, distance: 1)
    #expect(returned)
    #expect(history.current?.path == "/a/folder")
    #expect(!history.canGoBack)
    #expect(NavigationHistory(initialLocation: .home) == NavigationHistory())
}

@Test func historyMenusIncludeHomeAndRepeatedVisitsNearestFirst() {
    var history = NavigationHistory()
    let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b")
    history.visit(a)
    history.visit(b)
    history.visitHome()
    history.visit(a)

    let entries = history.entries(in: .back)
    #expect(entries.map(\.location) == [.home, .folder(b), .folder(a), .home])
    #expect(entries.map(\.distance) == [1, 2, 3, 4])
    #expect(history.entries(in: .forward).isEmpty)
    #expect(history.back == [a, b])
}

@Test func historyJumpsPreserveIntermediateVisitsForRoundTrips() {
    var history = NavigationHistory()
    let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c")
    history.visit(a)
    history.visit(b)
    history.visitHome()
    history.visit(c)
    let original = history

    let jumpedBack = history.go(.back, distance: 3)
    #expect(jumpedBack)
    #expect(history.location == .folder(a))
    #expect(history.entries(in: .forward).map(\.location) == [.folder(b), .home, .folder(c)])
    #expect(history.entries(in: .forward).map(\.distance) == [1, 2, 3])
    let jumpedForward = history.go(.forward, distance: 3)
    #expect(jumpedForward)
    #expect(history == original)

    let returnedHome = history.go(.back, distance: 4)
    #expect(returnedHome)
    #expect(history.location == .home)
    #expect(!history.canGoBack)
    let restored = history.go(.forward, distance: 4)
    #expect(restored)
    #expect(history == original)
}

@Test func invalidHistoryJumpDistancesLeaveBothStacksUnchanged() {
    var history = NavigationHistory()
    history.visit(URL(fileURLWithPath: "/a"))
    history.visit(URL(fileURLWithPath: "/b"))
    history.goBack()
    let original = history

    for direction in [NavigationHistory.Direction.back, .forward] {
        for distance in [Int.min, -1, 0, 2, Int.max] {
            let jumped = history.go(direction, distance: distance)
            #expect(!jumped)
            #expect(history == original)
        }
    }
    var empty = NavigationHistory()
    let wentBack = empty.go(.back, distance: 1)
    let wentForward = empty.go(.forward, distance: 1)
    #expect(!wentBack)
    #expect(!wentForward)
    #expect(empty == NavigationHistory())
}

@Test func repeatedHistoryDestinationsRemainDistinctJumpTargets() {
    var history = NavigationHistory()
    let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c")
    history.visit(a)
    history.visit(b)
    history.visit(a)
    history.visit(c)

    #expect(history.entries(in: .back).map(\.location) == [.folder(a), .folder(b), .folder(a), .home])
    let jumped = history.go(.back, distance: 3)
    #expect(jumped)
    #expect(history.current == a)
    #expect(history.entries(in: .back).map(\.location) == [.home])
    #expect(history.entries(in: .forward).map(\.location) == [.folder(b), .folder(a), .folder(c)])
}

@Test func visitingAfterHistoryJumpClearsOnlyTheForwardBranch() {
    var history = NavigationHistory()
    let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c"), d = URL(fileURLWithPath: "/d")
    history.visit(a)
    history.visit(b)
    history.visit(c)
    let jumped = history.go(.back, distance: 2)
    #expect(jumped)
    let afterJump = history
    history.visit(a)
    #expect(history == afterJump)
    history.visit(d)
    #expect(history.current == d)
    #expect(history.entries(in: .back).map(\.location) == [.folder(a), .home])
    #expect(history.entries(in: .forward).isEmpty)
    #expect(!history.canGoForward)
}

@Test func historySnapshotsAndPanesRemainIndependent() {
    var primary = NavigationHistory()
    primary.visit(URL(fileURLWithPath: "/primary"))
    primary.visit(URL(fileURLWithPath: "/shared"))
    let snapshot = primary
    let entries = snapshot.entries(in: .back)
    var secondary = NavigationHistory()
    secondary.visit(URL(fileURLWithPath: "/secondary"))
    let secondarySnapshot = secondary

    let primaryJumped = primary.go(.back, distance: 2)
    #expect(primaryJumped)
    #expect(primary != snapshot)
    #expect(snapshot.current?.path == "/shared")
    #expect(entries.map(\.location) == [.folder(URL(fileURLWithPath: "/primary")), .home])
    #expect(secondary == secondarySnapshot)
    let secondaryJumped = secondary.go(.back, distance: 1)
    #expect(secondaryJumped)
    #expect(secondary.location == .home)
    #expect(primary.location == .home)
    #expect(snapshot.entries(in: .forward).isEmpty)
}

@Test func scopedTagLocationPreservesExactTagAndNormalizesOnlyLexicalRoots() throws {
    let scope = try ScopedTagLocation(tag: " Work * ", roots: [
        URL(fileURLWithPath: "/z/../a/./nested/.."), URL(fileURLWithPath: "/b"),
        URL(fileURLWithPath: "/a/"), URL(fileURLWithPath: "/../../b")
    ])
    #expect(scope.tag == " Work * ")
    #expect(scope.roots.map(\.path) == ["/a", "/b"])
    #expect(scope == (try ScopedTagLocation(tag: " Work * ", roots: Array(scope.roots.reversed()))))
    #expect(NavigationHistory.Location.scopedTag(scope).url == nil)
    #expect(NavigationHistory.Location.scopedTag(scope) != .home)
}

@Test(arguments: ["https://example.invalid/root", "file://remote.invalid/root", "file:///root?q=1", "file:///root#part", "file:///root%00suffix"])
func scopedTagLocationRejectsTheWholeScopeWhenAnyRootIsInvalid(_ invalid: String) throws {
    let bad = try #require(URL(string: invalid))
    #expect(throws: ScopedTagResults.ValidationError.self) {
        try ScopedTagLocation(tag: "Work", roots: [URL(fileURLWithPath: "/valid"), bad])
    }
}

@Test func scopedTagLocationRequiresAnExactNonemptyTagAndExplicitRoots() throws {
    #expect(throws: ScopedTagResults.ValidationError.emptyTag) { try ScopedTagLocation(tag: "", roots: [URL(fileURLWithPath: "/a")]) }
    #expect(throws: ScopedTagResults.ValidationError.emptyRoots) { try ScopedTagLocation(tag: "Work", roots: []) }
    #expect(try ScopedTagLocation(tag: " ", roots: [URL(fileURLWithPath: "/")]).tag == " ")
}

@Test(arguments: [false, true])
func scopedHistoryRoundTripsBothPaneSeedsWithoutTreatingScopeAsHome(_ companion: Bool) throws {
    let folder = URL(fileURLWithPath: "/folder")
    let scope = try ScopedTagLocation(tag: "Work", roots: [URL(fileURLWithPath: "/explicit")])
    var history = NavigationHistory(initialLocation: companion ? .folder(folder) : .home)
    let seed = history.location
    history.visit(.scopedTag(scope))
    let virtual = history
    #expect(history.current == nil)
    #expect(history.entries(in: .back).map(\.location) == [seed])
    history.visit(folder)
    #expect(history.entries(in: .back).first?.location == .scopedTag(scope))
    let backToScope = history.go(.back, distance: 1)
    #expect(backToScope)
    #expect(history.location == virtual.location)
    let backToSeed = history.go(.back, distance: 1)
    #expect(backToSeed)
    #expect(history.location == seed)
    let forwardToScope = history.go(.forward, distance: 1)
    #expect(forwardToScope)
    #expect(history.location == .scopedTag(scope))
    #expect(history.entries(in: .forward).first?.location == .folder(folder))
}

@Test func scopedHistoryUsesDescriptorEqualityWithoutRequestIdentity() throws {
    let a = try ScopedTagLocation(tag: "Work", roots: [URL(fileURLWithPath: "/a")])
    let same = try ScopedTagLocation(tag: "Work", roots: [URL(fileURLWithPath: "/a/../a")])
    let b = try ScopedTagLocation(tag: "Work", roots: [URL(fileURLWithPath: "/b")])
    var history = NavigationHistory(initialLocation: .scopedTag(a))
    history.visit(.scopedTag(same))
    #expect(!history.canGoBack)
    history.visit(.scopedTag(b))
    #expect(history.entries(in: .back).map(\.location) == [.scopedTag(a)])
}
