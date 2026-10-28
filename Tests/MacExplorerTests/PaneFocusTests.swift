import AppKit
import Testing
@testable import MacExplorer

@Test @MainActor func focusingEmptyPaneSearchActivatesWithoutEditing() {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let search = PaneSearchField(frame: NSRect(x: 20, y: 20, width: 200, height: 28))
    window.contentView?.addSubview(search)
    var activations = 0
    search.activate = { activations += 1 }
    #expect(window.makeFirstResponder(search))
    #expect(activations == 1)
    #expect(search.stringValue.isEmpty)
    #expect(window.makeFirstResponder(nil))
    #expect(window.makeFirstResponder(search))
    #expect(activations == 2)
}
