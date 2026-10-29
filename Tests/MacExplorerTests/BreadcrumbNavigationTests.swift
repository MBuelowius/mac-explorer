import AppKit
import Testing
@testable import MacExplorer

@MainActor
private func breadcrumbPointer(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags = [], at point: NSPoint = NSPoint(x: 12, y: 12)) throws -> NSEvent {
    let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0,
                                              windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
    if [.otherMouseDown, .otherMouseDragged, .otherMouseUp].contains(type) {
        // NSEvent's factory leaves other-mouse events at button zero.
        let pointer = try #require(event.cgEvent)
        pointer.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        return try #require(NSEvent(cgEvent: pointer))
    }
    return event
}

@MainActor
private final class BreadcrumbActionRecorder: NSObject {
    var activations: [BreadcrumbActivation] = []

    @objc func record(_ sender: BreadcrumbButton) {
        activations.append(sender.activation)
    }
}

@Test @MainActor func breadcrumbModifiersOnlyChangePointerActivation() throws {
    #expect(BreadcrumbActivation(event: nil) == .currentPane)
    #expect(BreadcrumbActivation(event: try breadcrumbPointer(.leftMouseDown)) == .currentPane)
    #expect(BreadcrumbActivation(event: try breadcrumbPointer(.leftMouseUp, modifiers: [.shift, .option])) == .currentPane)
    #expect(BreadcrumbActivation(event: try breadcrumbPointer(.leftMouseDown, modifiers: .command)) == .newTab)
    #expect(BreadcrumbActivation(event: try breadcrumbPointer(.leftMouseUp, modifiers: [.command, .shift])) == .newTab)
    let middle = try breadcrumbPointer(.otherMouseUp)
    #expect(middle.buttonNumber == 2)
    #expect(BreadcrumbActivation(event: middle) == .newTab)
    #expect(BreadcrumbActivation(event: try breadcrumbPointer(.rightMouseUp, modifiers: .command)) == .currentPane)
    let keyboard = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                               timestamp: 0, windowNumber: 0, context: nil,
                                               characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
    #expect(BreadcrumbActivation(event: keyboard) == .currentPane)
}

@Test @MainActor func breadcrumbMiddleClickRequiresMatchingReleaseAndDoesNotLeakIntoPlainActivation() throws {
    _ = NSApplication.shared
    let recorder = BreadcrumbActionRecorder()
    let button = BreadcrumbButton(title: "Parent", target: recorder, action: #selector(BreadcrumbActionRecorder.record(_:)))
    button.frame = NSRect(x: 0, y: 0, width: 100, height: 28)
    let down = try breadcrumbPointer(.otherMouseDown)
    let up = try breadcrumbPointer(.otherMouseUp)

    button.otherMouseUp(with: up)
    #expect(recorder.activations.isEmpty)
    button.otherMouseDown(with: down)
    #expect(recorder.activations.isEmpty)
    button.otherMouseUp(with: up)
    #expect(recorder.activations == [.newTab])
    #expect(button.activation == .currentPane)

    button.performClick(nil)
    #expect(recorder.activations == [.newTab, .currentPane])

    button.otherMouseDown(with: down)
    let outside = NSPoint(x: 150, y: 12)
    button.otherMouseDragged(with: try breadcrumbPointer(.otherMouseDragged, at: outside))
    button.otherMouseUp(with: try breadcrumbPointer(.otherMouseUp, at: outside))
    button.isEnabled = false
    button.otherMouseDown(with: down)
    button.otherMouseUp(with: up)
    #expect(recorder.activations == [.newTab, .currentPane])
}

extension AppKitWindowTests {
@Test @MainActor func breadcrumbsRouteToTheirOwnPaneOrTheTabOpenerAndIgnoreCurrentFolder() {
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
    defer { primary.current = nil; secondary.current = nil }
    primary.current = URL(fileURLWithPath: "/breadcrumb-tests/primary/child")
    secondary.current = URL(fileURLWithPath: "/breadcrumb-tests/secondary/child")
    var primaryVisits: [URL] = []
    var secondaryVisits: [URL] = []
    var tabs: [URL] = []
    primary.navigate = { primaryVisits.append($0) }
    secondary.navigate = { secondaryVisits.append($0) }
    primary.openInNewTab = { tabs.append($0) }
    secondary.openInNewTab = { tabs.append($0) }
    let firstParent = primary.current!.deletingLastPathComponent()
    let secondParent = secondary.current!.deletingLastPathComponent()
    let root = URL(fileURLWithPath: "/", isDirectory: true)

    primary.openBreadcrumb(firstParent, activation: .currentPane)
    secondary.openBreadcrumb(secondParent, activation: .currentPane)
    secondary.openBreadcrumb(secondParent, activation: .newTab)
    primary.openBreadcrumb(root, activation: .newTab)
    secondary.openBreadcrumb(root, activation: .currentPane)
    for activation in [BreadcrumbActivation.currentPane, .newTab] {
        primary.openBreadcrumb(primary.current!, activation: activation)
        secondary.openBreadcrumb(secondary.current!, activation: activation)
    }
    #expect(primaryVisits == [firstParent])
    #expect(secondaryVisits == [secondParent, root])
    #expect(tabs == [secondParent, root])

    primary.current = root
    primary.openBreadcrumb(root, activation: .currentPane)
    primary.openBreadcrumb(root, activation: .newTab)
    #expect(primaryVisits == [firstParent])
    #expect(tabs == [secondParent, root])
}

@Test @MainActor func nativeBreadcrumbButtonsAndOverflowMenusKeepOrdinaryPaneRouting() throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let delegate = ExplorerApp()
    application.delegate = delegate
    defer {
        defer { withExtendedLifetime(delegate) {} }
        application.delegate = previousDelegate
    }
    let address = AddressBar(frame: NSRect(x: 0, y: 0, width: 250, height: 32))
    defer { address.current = nil }
    address.current = URL(fileURLWithPath: "/breadcrumb-tests/parent/child")
    address.layoutSubtreeIfNeeded()
    var visits: [URL] = []
    var tabs: [URL] = []
    address.navigate = { visits.append($0) }
    address.openInNewTab = { tabs.append($0) }
    var pending: [NSView] = [address]
    var buttons: [BreadcrumbButton] = []
    var menus: [NSMenu] = []
    while let view = pending.popLast() {
        pending.append(contentsOf: view.subviews)
        if let button = view as? BreadcrumbButton { buttons.append(button) }
        if let popup = view as? NSPopUpButton, let menu = popup.menu { menus.append(menu) }
    }
    let parent = address.current!.deletingLastPathComponent()
    let parentButton = try #require(buttons.first { $0.url.path == parent.path })
    parentButton.performClick(nil)
    #expect(visits == [parent])
    let currentButton = try #require(buttons.first { $0.url.path == address.current!.path })
    currentButton.performClick(nil)
    #expect(visits == [parent])
    let overflow = try #require(menus.first { $0.title == "Parent Folders" })
    let hiddenIndex = try #require(overflow.items.firstIndex { $0.representedObject is URL })
    let hidden = try #require(overflow.item(at: hiddenIndex)?.representedObject as? URL)
    overflow.performActionForItem(at: hiddenIndex)
    #expect(visits == [parent, hidden])
    let tabItem = try #require(overflow.item(at: hiddenIndex + 1))
    #expect(tabItem.isAlternate)
    #expect(tabItem.keyEquivalentModifierMask == .command)
    overflow.performActionForItem(at: hiddenIndex + 1)
    #expect(tabs == [hidden])
    let folderMenu = try #require(menus.first { $0.items.first?.representedObject as? URL == parent })
    folderMenu.performActionForItem(at: 1)
    #expect(visits == [parent, hidden, parent])
    folderMenu.performActionForItem(at: 2)
    #expect(tabs == [hidden, parent])
    let currentMenu = try #require(menus.first { $0.items.first?.representedObject as? URL == address.current })
    currentMenu.performActionForItem(at: 1)
    currentMenu.performActionForItem(at: 2)
    #expect(visits == [parent, hidden, parent])
    #expect(tabs == [hidden, parent])
}
}
