import Foundation
import Testing
@testable import ExplorerCore

@Test func homeParticipatesInBackAndForwardNavigation() {
    var history = NavigationHistory()
    let folder = URL(fileURLWithPath: "/Downloads")
    history.visit(folder)
    #expect(history.canGoBack)
    history.goBack()
    #expect(history.location == .home)
    #expect(history.canGoForward)
    history.goForward()
    #expect(history.current == folder)
    history.visitHome()
    history.goBack()
    #expect(history.current == folder)
    history.visit(URL(fileURLWithPath: "/Documents"))
    #expect(!history.canGoForward)
}

@Test func discoversOnlyExistingCloudFoldersAndDeduplicatesAliases() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let oneDrive = try fixture.folder("Library/CloudStorage/OneDrive-Personal")
    let dropbox = try fixture.folder("Library/CloudStorage/Dropbox")
    _ = try fixture.folder("Library/Mobile Documents/com~apple~CloudDocs")
    _ = try fixture.file("Library/CloudStorage/not-a-drive.txt")
    _ = try fixture.folder("Library/CloudStorage/.hidden")
    try FileManager.default.createSymbolicLink(at: fixture.root.appendingPathComponent("Dropbox"), withDestinationURL: dropbox)
    let drives = try CloudDrive.discover(home: fixture.root)
    #expect(drives.count == 3)
    #expect(drives.contains { $0.url.resolvingSymlinksInPath().path == oneDrive.resolvingSymlinksInPath().path && $0.title == "OneDrive · Personal" })
    #expect(drives.contains { $0.title == "iCloud Drive" })
    #expect(drives.filter { $0.title == "Dropbox" }.count == 1)
}

@Test func missingCloudLocationsAreAnEmptyCatalog() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    #expect(try CloudDrive.discover(home: fixture.root).isEmpty)
}

@Test func pathContainmentRespectsDirectoryBoundaries() {
    let root = URL(fileURLWithPath: "/Volumes/Test")
    #expect(root.isWithin(root))
    #expect(URL(fileURLWithPath: "/Volumes/Test/folder").isWithin(root))
    #expect(!URL(fileURLWithPath: "/Volumes/Test Other/folder").isWithin(root))
    #expect(URL(fileURLWithPath: "/a").isWithin(URL(fileURLWithPath: "/")))
}

@Test func breadcrumbAncestorsKeepCompletePathsAndNormalizeParents() {
    let paths = NavigationHistory.ancestors(of: URL(fileURLWithPath: "/Users/Max/old/../Projekt ü"))
    #expect(paths.map(\.path) == ["/", "/Users", "/Users/Max", "/Users/Max/Projekt ü"])
    #expect(NavigationHistory.ancestors(of: URL(fileURLWithPath: "/")).map(\.path) == ["/"])
}

@Test func pathDropdownsContainEveryBrowsableFolder() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    for index in 0..<35 { _ = try fixture.folder("Folder \(index)") }
    _ = try fixture.folder(".Hidden")
    _ = try fixture.folder("App.app")
    _ = try fixture.file("Document.txt")
    let reader = DirectoryReader()
    let visible = try await reader.childFolders(in: fixture.root)
    #expect(visible.count == 35)
    #expect(visible.map(\.lastPathComponent).prefix(3) == ["Folder 0", "Folder 1", "Folder 2"])
    let hidden = try await reader.childFolders(in: fixture.root, showHidden: true)
    #expect(hidden.count == 36)
    #expect(hidden.contains { $0.lastPathComponent == ".Hidden" })
}

@Test func omnibarResolvesUniquePrefixesAndPreservesExactFolders() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let receipt = try fixture.folder("Receipts")
    _ = try fixture.folder("Records")
    let reader = DirectoryReader()
    #expect(try await reader.resolveFolderAddress(receipt.path).path == receipt.path)
    #expect(try await reader.resolveFolderAddress(fixture.root.path + "/recei").resolvingSymlinksInPath().path == receipt.resolvingSymlinksInPath().path)
    await #expect(throws: ExplorerError.self) { try await reader.resolveFolderAddress(fixture.root.path + "/Rec") }
    let file = try fixture.file("Document.txt")
    await #expect(throws: ExplorerError.self) { try await reader.resolveFolderAddress(file.path) }
}

@Test func reordersTabsAndMovesThemBetweenWindows() {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID(), first = UUID(), second = UUID()
    var layout = TabArrangement([.init(id: a, group: first), .init(id: b, group: first), .init(id: c, group: first), .init(id: d, group: second)])
    let reordered = layout.move(c, into: first, before: a)
    #expect(reordered)
    #expect(layout.tabs.map(\.id) == [c, a, b, d])
    let moved = layout.move(a, into: second)
    #expect(moved)
    #expect(layout.tabs.map(\.id) == [c, b, d, a])
    #expect(layout.tabs.last?.group == second)
    let detached = UUID()
    let separated = layout.move(b, into: detached)
    #expect(separated)
    #expect(layout.tabs.last == .init(id: b, group: detached))
}

@Test func staleAndInvalidTabDropsLeaveTheArrangementUnchanged() {
    let a = UUID(), b = UUID(), first = UUID(), second = UUID()
    let original: [TabPlacement] = [.init(id: a, group: first), .init(id: b, group: second)]
    var layout = TabArrangement(original)
    let stale = layout.move(UUID(), into: first)
    let wrongGroup = layout.move(a, into: first, before: b)
    let selfDrop = layout.move(a, into: first, before: a)
    #expect(!stale)
    #expect(!wrongGroup)
    #expect(!selfDrop)
    #expect(layout.tabs == original)
}
