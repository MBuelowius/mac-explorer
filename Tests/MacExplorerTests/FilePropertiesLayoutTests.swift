import AppKit
import Testing
@testable import MacExplorer

@MainActor
private final class PropertiesLayoutApplication: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor
private func layoutViews(in view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { layoutViews(in: $0) }
}

@MainActor
private final class PropertiesLayoutFixture {
    let root: URL
    let controller: FilePropertiesWindowController
    let window: NSWindow
    private let applicationDelegate = PropertiesLayoutApplication()
    private let previousDelegate: (any NSApplicationDelegate)?

    init(symbolicLink: Bool = false, longPath: Bool = false) throws {
        root = try AppKitWindowTests.temporaryRoot("PropertiesLayout-\(UUID().uuidString)")
        var directory = root
        do {
            if longPath {
                for index in 0..<7 {
                    directory.appendPathComponent("Location \(index) " + String(repeating: "readable path ", count: 8))
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let target = directory.appendingPathComponent("fixture.txt")
            try #require(FileManager.default.createFile(atPath: target.path, contents: Data()))
            let url = symbolicLink ? directory.appendingPathComponent("link.txt") : target
            if symbolicLink { try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target) }
            previousDelegate = NSApplication.shared.delegate
            NSApplication.shared.delegate = applicationDelegate
            controller = FilePropertiesWindowController(url: url, dateTimeFormat: .system)
            window = controller.window!
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            controller.showWindow(nil)
        } catch {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record(error) }
            throw error
        }
    }

    func page(_ name: String, size: NSSize) throws -> (NSScrollView, NSStackView) {
        window.setContentSize(size)
        window.layoutIfNeeded()
        #expect(window.contentView?.frame.size == size)
        let tabs = try #require(layoutViews(in: controller.properties.view).compactMap { $0 as? NSTabView }.first)
        tabs.selectTabViewItem(withIdentifier: name)
        controller.properties.view.layoutSubtreeIfNeeded()
        let scroll = try #require(tabs.selectedTabViewItem?.view as? NSScrollView)
        scroll.layoutSubtreeIfNeeded()
        let document = try #require(scroll.documentView as? NSStackView)
        document.layoutSubtreeIfNeeded()
        return (scroll, document)
    }


    func checkFooter() throws {
        let view = controller.properties.view
        let done = try #require(view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Done" })
        let status = try #require(view.subviews.compactMap { $0 as? NSTextField }.first)
        let tabs = try #require(view.subviews.compactMap { $0 as? NSTabView }.first)
        #expect(view.visibleRect.contains(done.frame))
        #expect(view.visibleRect.contains(status.frame))
        #expect(!tabs.frame.intersects(done.frame))
        #expect(!status.frame.intersects(done.frame))
        #expect(done.keyEquivalent == "\r")
    }

    func cleanup() {
        // No fixture starts size, checksum, comparison or listing work; there is nothing to drain.
        controller.properties.cancelOperations()
        window.contentViewController = nil
        window.orderOut(nil)
        window.close()
        NSApplication.shared.delegate = previousDelegate
        withExtendedLifetime(applicationDelegate) {}
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }
}

@MainActor
private func checkTop(_ scroll: NSScrollView, _ document: NSStackView) throws {
    let first = try #require(document.arrangedSubviews.first)
    let clip = scroll.contentView
    let frame = first.convert(first.bounds, to: clip)
    let distance = clip.isFlipped ? frame.minY - clip.bounds.minY : clip.bounds.maxY - frame.maxY
    #expect(abs(distance - document.edgeInsets.top) < 1)
    #expect(first.visibleRect.contains(first.bounds))
}

@MainActor
private func checkReachable(_ scroll: NSScrollView, _ document: NSStackView) {
    let controls = layoutViews(in: document).filter { $0 is NSControl || $0 is NSGridView }
    for control in controls where !control.isHidden && control.bounds.height > 0 {
        let rect = control.convert(control.bounds, to: document)
        #expect(rect.minX >= document.bounds.minX - 1)
        #expect(rect.maxX <= document.bounds.maxX + 1)
        #expect(rect.minY >= document.bounds.minY - 1)
        #expect(rect.maxY <= document.bounds.maxY + 1)
        control.scrollToVisible(control.bounds)
        scroll.reflectScrolledClipView(scroll.contentView)
        if control.bounds.height <= scroll.contentView.bounds.height {
            #expect(control.visibleRect.insetBy(dx: -1, dy: -1).contains(control.bounds))
        }
    }
    if let last = document.arrangedSubviews.last {
        last.scrollToVisible(last.bounds)
        #expect(last.visibleRect.insetBy(dx: -1, dy: -1).contains(last.bounds))
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct FilePropertiesLayoutTests {
    @Test func shortPagesStartAtTopAndControlsRemainReachableAfterResize() throws {
        let fixture = try PropertiesLayoutFixture(symbolicLink: true)
        defer { fixture.cleanup() }
        for size in [NSSize(width: 560, height: 700), NSSize(width: 520, height: 420), NSSize(width: 560, height: 700)] {
            for name in ["Security", "Details", "Link"] {
                let (scroll, document) = try fixture.page(name, size: size)
                if size.height == 700 { try checkTop(scroll, document) }
                // Revisited tabs may preserve their scroll position after a smaller viewport.
                scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? 0 : max(0, document.bounds.height - scroll.contentView.bounds.height)))
                scroll.reflectScrolledClipView(scroll.contentView)
                try checkTop(scroll, document)
                checkReachable(scroll, document)
                try fixture.checkFooter()
            }
        }
    }

    @Test func longGeneralAndHashesStartAtTopAndWrapWithoutClipping() throws {
        for size in [NSSize(width: 560, height: 700), NSSize(width: 520, height: 420)] {
            let fixture = try PropertiesLayoutFixture(longPath: true)
            defer { fixture.cleanup() }
            for name in ["General", "Hashes"] {
                let (scroll, document) = try fixture.page(name, size: size)
                try checkTop(scroll, document)
                #expect(document.bounds.height > scroll.contentView.bounds.height)
                let fields = layoutViews(in: document).compactMap { $0 as? NSTextField }
                let wrapped = try #require(fields.first { name == "General" ? $0.accessibilityLabel() == "Location" : $0.stringValue.hasPrefix("Compute compares") })
                #expect(wrapped.cell?.wraps == true)
                #expect(wrapped.frame.height > wrapped.font!.boundingRectForFont.height)
                let needed = try #require(wrapped.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: wrapped.bounds.width, height: .greatestFiniteMagnitude))
                #expect(wrapped.bounds.height + 1 >= needed.height)
                if name == "General" { #expect(wrapped.stringValue == fixture.controller.properties.url.path) }
                checkReachable(scroll, document)
                try fixture.checkFooter()
            }
        }
    }
}
}
