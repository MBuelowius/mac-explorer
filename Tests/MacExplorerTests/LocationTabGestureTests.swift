import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private func locationPointer(_ type: NSEvent.EventType, in view: NSView, at point: NSPoint,
                             modifiers: NSEvent.ModifierFlags = [], buttonNumber: Int = 2) throws -> NSEvent {
    let event = try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                                              modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                              context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
    guard [.otherMouseDown, .otherMouseDragged, .otherMouseUp].contains(type) else { return event }
    // The NSEvent factory leaves other-mouse events at button zero. Nothing is posted.
    let pointer = try #require(event.cgEvent)
    pointer.setIntegerValueField(.mouseEventButtonNumber, value: Int64(buttonNumber))
    return try #require(NSEvent(cgEvent: pointer))
}

@MainActor
private final class LocationGestureRows: NSObject, NSOutlineViewDataSource {
    let home = FolderNode("Home", symbol: "house")
    let group = FolderNode("Folders", url: URL(fileURLWithPath: "/location-gestures/group"), section: true)
    let favorite = FolderNode("Favorite", url: URL(fileURLWithPath: "/location-gestures/favorite"))
    let folder = FolderNode("Folder", url: URL(fileURLWithPath: "/location-gestures/folder"))
    let volume = FolderNode("Volume", url: URL(fileURLWithPath: "/location-gestures/volume"), symbol: "externaldrive")
    let tag = FolderNode("Red", url: URL(fileURLWithPath: "/location-gestures/tag"))
    let allTags = FolderNode("All Tags", url: URL(fileURLWithPath: "/location-gestures/all-tags"))
    let unsupported = FolderNode("Virtual", url: URL(string: "https://example.invalid/location"))

    override init() {
        super.init()
        tag.tag = FileTag("Red")
        allTags.allTags = true
        folder.children = [FolderNode("Child", url: folder.url!.appendingPathComponent("child"))]
        group.children = [favorite, folder, volume, tag, allTags, unsupported]
        for node in [home, group] + group.children { node.loaded = true }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? FolderNode)?.children.count ?? 2
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? FolderNode)?.children ?? [home, group])[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        let node = item as! FolderNode
        return node.section || !node.children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, objectValueFor tableColumn: NSTableColumn?, byItem item: Any?) -> Any? {
        (item as? FolderNode)?.title
    }
}

@MainActor
private final class LocationGestureSidebar {
    let tree = FolderTree()
    let rows = LocationGestureRows()
    var outline: FolderOutline { tree.outline }

    init() {
        _ = NSApplication.shared
        tree.view.frame = NSRect(x: 0, y: 0, width: 360, height: 600)
        outline.frame = tree.view.bounds
        outline.tableColumns[0].width = 360
        outline.dataSource = rows
        outline.reloadData()
        outline.expandItem(rows.group)
    }

    func row(_ node: FolderNode) throws -> Int {
        try #require((0..<outline.numberOfRows).first { outline.item(atRow: $0) as? FolderNode === node })
    }

    func point(_ node: FolderNode) throws -> NSPoint {
        let frame = outline.rect(ofRow: try row(node))
        return NSPoint(x: frame.midX, y: frame.midY)
    }
}

@Suite @MainActor
struct LocationTabGestureTests {
    @Test func onlyCommandPrimaryAndPhysicalMiddlePressesStartFolderTabs() throws {
        _ = NSApplication.shared
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 32))
        let point = NSPoint(x: 12, y: 12)
        let url = URL(fileURLWithPath: "/location-gestures/folder")
        for modifiers in [NSEvent.ModifierFlags(), .control, [.command, .control], .shift, .option] {
            let event = try locationPointer(.leftMouseDown, in: view, at: point, modifiers: modifiers)
            #expect(LocationTabPress(event: event, url: url) == nil)
        }
        for modifiers in [NSEvent.ModifierFlags.control, [.command, .control]] {
            let event = try locationPointer(.otherMouseDown, in: view, at: point, modifiers: modifiers)
            #expect(event.buttonNumber == 2)
            #expect(LocationTabPress(event: event, url: url) == nil)
        }
        let command = try locationPointer(.leftMouseDown, in: view, at: point, modifiers: [.command, .shift])
        let primaryPress = try #require(LocationTabPress(event: command, url: url))
        #expect(primaryPress.buttonNumber == 0)
        #expect(primaryPress.matchesRelease(try locationPointer(.leftMouseUp, in: view, at: point)))
        #expect(!primaryPress.matchesRelease(try locationPointer(.otherMouseUp, in: view, at: point)))
        let middle = try locationPointer(.otherMouseDown, in: view, at: point)
        #expect(middle.buttonNumber == 2)
        let middlePress = try #require(LocationTabPress(event: middle, url: url))
        #expect(middlePress.buttonNumber == 2)
        #expect(middlePress.matchesRelease(try locationPointer(.otherMouseUp, in: view, at: point)))
        #expect(!middlePress.matchesRelease(try locationPointer(.otherMouseUp, in: view, at: point, buttonNumber: 3)))
        #expect(LocationTabPress(event: command, url: nil) == nil)
        #expect(LocationTabPress(event: command, url: URL(string: "https://example.invalid/location")) == nil)
        for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp, .leftMouseUp, .otherMouseUp] {
            #expect(LocationTabPress(event: try locationPointer(type, in: view, at: point, modifiers: .command), url: url) == nil)
        }
        #expect(LocationTabPress(event: try locationPointer(.otherMouseDown, in: view, at: point, buttonNumber: 3), url: url) == nil)
        for (characters, keyCode) in [(" ", UInt16(49)), ("\r", UInt16(36))] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                    timestamp: 0, windowNumber: 0, context: nil,
                                                    characters: characters, charactersIgnoringModifiers: characters,
                                                    isARepeat: false, keyCode: keyCode))
            #expect(LocationTabPress(event: event, url: url) == nil)
        }
    }

    @Test func homeControlDispatchKeepsOrdinaryActionAndCapturesAlternateURL() throws {
        _ = NSApplication.shared
        let home = HomeView()
        let first = URL(fileURLWithPath: "/location-gestures/first")
        let second = URL(fileURLWithPath: "/location-gestures/second")
        var visits: [URL] = []
        var destinations: [(URL, HomeLocationDestination)] = []
        home.navigate = { visits.append($0) }
        home.openDestination = { destinations.append(($0, $1)) }
        let button = home.locationButton("First", url: first)
        button.frame = NSRect(x: 0, y: 0, width: 120, height: 32)
        let point = NSPoint(x: 12, y: 12)

        // performClick exercises the inherited button action without an unattached AX press.
        button.performClick(nil)
        #expect(visits == [first])
        button.mouseDown(with: try locationPointer(.leftMouseDown, in: button, at: point, modifiers: .command))
        #expect(destinations.isEmpty)
        button.url = second
        button.mouseDragged(with: try locationPointer(.leftMouseDragged, in: button, at: point))
        button.mouseUp(with: try locationPointer(.leftMouseUp, in: button, at: point))
        button.mouseUp(with: try locationPointer(.leftMouseUp, in: button, at: point))
        #expect(destinations.map(\.0) == [first])
        #expect(destinations.map(\.1) == [.newTab])
        #expect(visits == [first])

        button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: point))
        #expect(destinations.count == 1)
        button.url = first
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: point))
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: point))
        button.rightMouseUp(with: try locationPointer(.rightMouseUp, in: button, at: point, modifiers: .command))
        button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: point, buttonNumber: 3))
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: point, buttonNumber: 3))
        #expect(destinations.map(\.0) == [first, second])
        #expect(destinations.map(\.1) == [.newTab, .newTab])
        #expect(visits == [first])
        button.performClick(nil)
        #expect(visits == [first, first])
    }

    @Test func homeMiddleRequiresEnabledMatchingReleaseInsideTheButtonAndOptIn() throws {
        _ = NSApplication.shared
        let home = HomeView()
        let url = URL(fileURLWithPath: "/location-gestures/folder")
        var tabs: [URL] = []
        home.openDestination = { url, destination in
            #expect(destination == .newTab)
            tabs.append(url)
        }
        let button = home.locationButton("Folder", url: url)
        button.frame = NSRect(x: 0, y: 0, width: 120, height: 32)
        let inside = NSPoint(x: 12, y: 12)
        let outside = NSPoint(x: 150, y: 12)
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: inside))
        button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: inside))
        button.otherMouseDragged(with: try locationPointer(.otherMouseDragged, in: button, at: outside))
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: outside))
        button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: inside))
        button.isEnabled = false
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: inside))
        button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: inside))
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: inside))
        #expect(tabs.isEmpty)

        let eject = LocationButton(title: "Eject", target: nil, action: nil)
        eject.url = url
        eject.frame = button.frame
        #expect(eject.openInNewTab == nil)
        eject.otherMouseDown(with: try locationPointer(.otherMouseDown, in: eject, at: inside))
        eject.otherMouseUp(with: try locationPointer(.otherMouseUp, in: eject, at: inside))
        #expect(tabs.isEmpty)
    }

    @Test func sidebarGesturesOpenFavoriteFolderAndVolumeWithoutSelectionOrNavigation() throws {
        let fixture = LocationGestureSidebar()
        let tree = fixture.tree
        let outline = fixture.outline
        var visits: [URL?] = []
        var tags: [String?] = []
        var tabs: [URL] = []
        tree.navigate = { visits.append($0) }
        tree.filterTag = { tags.append($0) }
        tree.openInNewTab = { tabs.append($0) }
        tree.selectTag("Red")
        let selected = outline.selectedRowIndexes

        for node in [fixture.rows.favorite, fixture.rows.folder, fixture.rows.volume] {
            let point = try fixture.point(node)
            #expect(outline.locationTabURL(at: point) == node.url)
            outline.mouseDown(with: try locationPointer(.leftMouseDown, in: outline, at: point, modifiers: .command))
            #expect(outline.selectedRowIndexes == selected)
            outline.mouseUp(with: try locationPointer(.leftMouseUp, in: outline, at: point))
            outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: point))
            outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
            #expect(outline.selectedRowIndexes == selected)
        }
        #expect(tabs == [fixture.rows.favorite, fixture.rows.folder, fixture.rows.volume].flatMap { [$0.url!, $0.url!] })
        #expect(tree.selectedTag == "Red")
        #expect(visits.isEmpty)
        #expect(tags.isEmpty)

        tree.select(fixture.rows.folder.url)
        let currentRow = outline.selectedRowIndexes
        let currentPoint = try fixture.point(fixture.rows.folder)
        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: currentPoint))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: currentPoint))
        #expect(tabs.last == fixture.rows.folder.url)
        #expect(outline.selectedRowIndexes == currentRow)
        #expect(visits.isEmpty)

        outline.selectRowIndexes(IndexSet(integer: try fixture.row(fixture.rows.favorite)), byExtendingSelection: false)
        #expect(visits == [fixture.rows.favorite.url])
    }

    @Test func sidebarCancelsReplacedRowsAndOutsideReleaseButAllowsSameItemReload() throws {
        let fixture = LocationGestureSidebar()
        let outline = fixture.outline
        var tabs: [URL] = []
        fixture.tree.openInNewTab = { tabs.append($0) }
        let point = try fixture.point(fixture.rows.folder)
        outline.mouseDown(with: try locationPointer(.leftMouseDown, in: outline, at: point, modifiers: .command))
        fixture.rows.group.children.swapAt(1, 2)
        outline.reloadData()
        outline.expandItem(fixture.rows.group)
        fixture.tree.select(fixture.rows.favorite.url)
        let selected = outline.selectedRowIndexes
        #expect(outline.locationTabURL(at: point) == fixture.rows.volume.url)
        outline.mouseUp(with: try locationPointer(.leftMouseUp, in: outline, at: point))
        outline.mouseUp(with: try locationPointer(.leftMouseUp, in: outline, at: point))
        #expect(tabs.isEmpty)
        #expect(outline.selectedRowIndexes == selected)

        let folderPoint = try fixture.point(fixture.rows.folder)
        let otherPoint = try fixture.point(fixture.rows.favorite)
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: folderPoint))
        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: folderPoint))
        outline.otherMouseDragged(with: try locationPointer(.otherMouseDragged, in: outline, at: otherPoint))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: otherPoint))
        outline.rightMouseUp(with: try locationPointer(.rightMouseUp, in: outline, at: folderPoint, modifiers: .command))
        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: folderPoint, buttonNumber: 3))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: folderPoint, buttonNumber: 3))
        #expect(tabs.isEmpty)
        #expect(outline.selectedRowIndexes == selected)

        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: folderPoint))
        outline.reloadData()
        outline.expandItem(fixture.rows.group)
        #expect(outline.item(atRow: outline.row(at: folderPoint)) as? FolderNode === fixture.rows.folder)
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: folderPoint))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: folderPoint))
        #expect(tabs == [fixture.rows.folder.url!])
    }

    @Test func sidebarCancelsReplacementEvenWhenItsURLAndFrameMatch() throws {
        let fixture = LocationGestureSidebar()
        let outline = fixture.outline
        var tabs: [URL] = []
        fixture.tree.openInNewTab = { tabs.append($0) }
        let node = fixture.rows.folder
        let point = try fixture.point(node)
        let frame = outline.rect(ofRow: try fixture.row(node))
        let index = try #require(fixture.rows.group.children.firstIndex { $0 === node })
        let replacement = FolderNode("Replacement", url: node.url)

        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: point))
        fixture.rows.group.children[index] = replacement
        outline.reloadData()
        outline.expandItem(fixture.rows.group)
        fixture.tree.select(fixture.rows.favorite.url)
        let selected = outline.selectedRowIndexes
        #expect(outline.item(atRow: outline.row(at: point)) as? FolderNode === replacement)
        #expect(outline.rect(ofRow: try fixture.row(replacement)) == frame)
        #expect(outline.locationTabURL(at: point) == node.url)
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
        #expect(tabs.isEmpty)
        #expect(outline.selectedRowIndexes == selected)

        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: point))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
        #expect(tabs == [replacement.url!])
        #expect(outline.selectedRowIndexes == selected)
    }

    @Test func sidebarCancelsReleaseOverDisclosureAndEjectForBothGestures() throws {
        for middle in [false, true] {
            let fixture = LocationGestureSidebar()
            let outline = fixture.outline
            var tabs: [URL] = []
            var visits: [URL?] = []
            var tags: [String?] = []
            fixture.tree.openInNewTab = { tabs.append($0) }
            fixture.tree.navigate = { visits.append($0) }
            fixture.tree.filterTag = { tags.append($0) }
            fixture.tree.selectTag("Red")
            let selected = outline.selectedRowIndexes

            for node in [fixture.rows.folder, fixture.rows.volume] {
                let row = try fixture.row(node)
                let point = try fixture.point(node)
                let excludedFrame: NSRect
                if node === fixture.rows.folder {
                    excludedFrame = outline.frameOfOutlineCell(atRow: row)
                } else {
                    let cell = try #require(outline.view(atColumn: 0, row: row, makeIfNecessary: true))
                    let eject = NSButton(title: "Eject", target: nil, action: nil)
                    eject.frame = NSRect(x: 20, y: 0, width: 60, height: max(20, cell.bounds.height))
                    cell.addSubview(eject)
                    excludedFrame = eject.convert(eject.bounds, to: outline)
                }
                #expect(!excludedFrame.isEmpty)
                let releasePoint = NSPoint(x: excludedFrame.midX, y: excludedFrame.midY)
                #expect(outline.rect(ofRow: row).contains(releasePoint))
                #expect(outline.item(atRow: outline.row(at: releasePoint)) as? FolderNode === node)
                #expect(outline.locationTabURL(at: point) == node.url)
                #expect(outline.locationTabURL(at: releasePoint) == nil)

                if middle {
                    outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: point))
                    outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: releasePoint))
                    outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
                } else {
                    outline.mouseDown(with: try locationPointer(.leftMouseDown, in: outline, at: point, modifiers: .command))
                    outline.mouseUp(with: try locationPointer(.leftMouseUp, in: outline, at: releasePoint))
                    outline.mouseUp(with: try locationPointer(.leftMouseUp, in: outline, at: point))
                }
                #expect(tabs.isEmpty)
                #expect(outline.selectedRowIndexes == selected)
            }
            #expect(!outline.isItemExpanded(fixture.rows.folder))
            #expect(fixture.tree.selectedTag == "Red")
            #expect(visits.isEmpty)
            #expect(tags.isEmpty)
        }
    }

    @Test func sidebarCancelsReleaseWhenThePressedItemBecomesATag() throws {
        for allTags in [false, true] {
            let fixture = LocationGestureSidebar()
            let outline = fixture.outline
            var tabs: [URL] = []
            fixture.tree.openInNewTab = { tabs.append($0) }
            let node = fixture.rows.folder
            let point = try fixture.point(node)
            #expect(outline.locationTabURL(at: point) == node.url)
            outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: point))
            if allTags { node.allTags = true }
            else { node.tag = FileTag("Red") }
            #expect(outline.item(atRow: outline.row(at: point)) as? FolderNode === node)
            #expect(outline.locationTabURL(at: point) == nil)
            outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
            node.tag = nil
            node.allTags = false
            outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
            #expect(tabs.isEmpty)
        }
    }

    @Test func controlMiddleDispatchDoesNotOpenHomeOrSidebarTabs() throws {
        let fixture = LocationGestureSidebar()
        let outline = fixture.outline
        let home = HomeView()
        let url = fixture.rows.folder.url!
        var homeTabs: [URL] = []
        var sidebarTabs: [URL] = []
        var visits: [URL] = []
        home.navigate = { visits.append($0) }
        home.openDestination = { url, destination in
            #expect(destination == .newTab)
            homeTabs.append(url)
        }
        fixture.tree.openInNewTab = { sidebarTabs.append($0) }
        fixture.tree.select(fixture.rows.favorite.url)
        let selected = outline.selectedRowIndexes
        let button = home.locationButton("Folder", url: url)
        button.frame = NSRect(x: 0, y: 0, width: 120, height: 32)
        let menu = try #require(button.menu)
        let sidebarMenu = try #require(outline.menu)
        let homePoint = NSPoint(x: 12, y: 12)
        let sidebarPoint = try fixture.point(fixture.rows.folder)

        for modifiers in [NSEvent.ModifierFlags.control, [.command, .control]] {
            button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: homePoint, modifiers: modifiers))
            outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: sidebarPoint, modifiers: modifiers))
            #expect(homeTabs.isEmpty)
            #expect(sidebarTabs.isEmpty)
            button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: homePoint, modifiers: modifiers))
            outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: sidebarPoint, modifiers: modifiers))
            button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: homePoint))
            outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: sidebarPoint))
            #expect(homeTabs.isEmpty)
            #expect(sidebarTabs.isEmpty)
            #expect(outline.selectedRowIndexes == selected)
        }
        #expect(button.menu === menu)
        #expect(outline.menu === sidebarMenu)
        #expect(visits.isEmpty)

        button.otherMouseDown(with: try locationPointer(.otherMouseDown, in: button, at: homePoint))
        button.otherMouseUp(with: try locationPointer(.otherMouseUp, in: button, at: homePoint))
        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: sidebarPoint))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: sidebarPoint))
        #expect(homeTabs == [url])
        #expect(sidebarTabs == [url])
        #expect(outline.selectedRowIndexes == selected)
    }

    @Test func sidebarHitMappingExcludesDisclosureHeadersTagsHomeAndRowButtons() throws {
        let fixture = LocationGestureSidebar()
        let outline = fixture.outline
        var tabs: [URL] = []
        var visits: [URL?] = []
        var tags: [String?] = []
        fixture.tree.openInNewTab = { tabs.append($0) }
        fixture.tree.navigate = { visits.append($0) }
        fixture.tree.filterTag = { tags.append($0) }
        fixture.tree.select(fixture.rows.favorite.url)
        let selected = outline.selectedRowIndexes
        for node in [fixture.rows.home, fixture.rows.group, fixture.rows.tag, fixture.rows.allTags, fixture.rows.unsupported] {
            let point = try fixture.point(node)
            #expect(outline.locationTabURL(at: point) == nil)
            outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: point))
            outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: point))
        }
        let row = try fixture.row(fixture.rows.folder)
        let disclosure = outline.frameOfOutlineCell(atRow: row)
        #expect(!disclosure.isEmpty)
        let disclosurePoint = NSPoint(x: disclosure.midX, y: disclosure.midY)
        #expect(outline.locationTabURL(at: disclosurePoint) == nil)
        outline.otherMouseDown(with: try locationPointer(.otherMouseDown, in: outline, at: disclosurePoint))
        outline.otherMouseUp(with: try locationPointer(.otherMouseUp, in: outline, at: disclosurePoint))
        #expect(!outline.isItemExpanded(fixture.rows.folder))
        outline.expandItem(fixture.rows.folder)
        #expect(outline.isItemExpanded(fixture.rows.folder))

        let volumeRow = try fixture.row(fixture.rows.volume)
        let cell = try #require(outline.view(atColumn: 0, row: volumeRow, makeIfNecessary: true))
        let eject = NSButton(title: "Eject", target: nil, action: nil)
        eject.frame = NSRect(x: 20, y: 0, width: 60, height: max(20, cell.bounds.height))
        cell.addSubview(eject)
        let ejectPoint = eject.convert(NSPoint(x: 30, y: 10), to: outline)
        #expect(outline.locationTabURL(at: ejectPoint) == nil)
        #expect(outline.locationTabURL(at: NSPoint(x: -1, y: -1)) == nil)
        #expect(tabs.isEmpty)
        #expect(visits.isEmpty)
        #expect(tags.isEmpty)
        #expect(outline.selectedRowIndexes == selected)
    }
}
