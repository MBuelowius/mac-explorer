import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

extension AppKitWindowTests {
@Suite @MainActor
struct StartupAppearanceTests {
    @Test(arguments: ["light", "dark", "system", "unknown"])
    func savedThemeAppliesBeforeFirstPropertiesWindow(_ theme: String) throws {
        let root = try AppKitWindowTests.temporaryRoot("StartupAppearance-\(UUID().uuidString)")
        defer {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record(error) }
        }
        let file = root.appendingPathComponent("fixture.txt")
        try Data().write(to: file)

        let nativeApplication = NSApplication.shared
        let previousDelegate = nativeApplication.delegate
        let previousAppearance = nativeApplication.appearance
        let windowAppearances = nativeApplication.windows.map { WindowAppearanceSnapshot(window: $0, appearance: $0.appearance) }
        let defaults = UserDefaults.standard
        let previousTheme = defaults.object(forKey: "explorerTheme")
        let application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json")))
        defer {
            nativeApplication.appearance = previousAppearance
            for snapshot in windowAppearances { snapshot.window?.appearance = snapshot.appearance }
            defaults.set(previousTheme, forKey: "explorerTheme")
            nativeApplication.delegate = previousDelegate
            withExtendedLifetime(application) {}
        }
        nativeApplication.delegate = application
        defaults.set(theme, forKey: "explorerTheme")

        nativeApplication.appearance = nil
        let systemMatch = try #require(nativeApplication.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]))
        let expectedName: NSAppearance.Name?
        switch theme {
        case "light": expectedName = .aqua
        case "dark": expectedName = .darkAqua
        default: expectedName = nil
        }
        let expectedMatch = expectedName ?? systemMatch
        let wrongName: NSAppearance.Name = expectedMatch == .aqua ? .darkAqua : .aqua
        nativeApplication.appearance = try #require(NSAppearance(named: wrongName))
        #expect(nativeApplication.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != expectedMatch)

        // Protocol dispatch keeps the regression compilable before the endpoint exists.
        let delegate: any NSApplicationDelegate = application
        delegate.applicationWillFinishLaunching?(Notification(name: NSApplication.willFinishLaunchingNotification, object: nativeApplication))
        #expect(nativeApplication.appearance?.name == expectedName)
        #expect(nativeApplication.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == expectedMatch)

        let controller = FilePropertiesWindowController(url: file)
        defer {
            // No size, checksum, comparison or listing action starts work to drain.
            controller.properties.cancelOperations()
            controller.window?.contentViewController = nil
            controller.window?.orderOut(nil)
            controller.window?.close()
        }
        let window = try #require(controller.window)
        window.isReleasedWhenClosed = false
        #expect(window.appearance == nil)
        #expect(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == expectedMatch)
        let content = try #require(window.contentView)
        #expect(content.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == expectedMatch)
    }
}
}
