import AppKit
import Darwin
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private final class PropertiesPermissionApplication: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor
private func propertiesPermissionViews(in view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { propertiesPermissionViews(in: $0) }
}

@MainActor
private final class PropertiesPermissionFixture {
    let root: URL
    let url: URL
    let target: URL
    let properties: FileProperties
    let window: NSWindow
    private let applicationDelegate = PropertiesPermissionApplication()
    // NSApplication.delegate is weak, including when another fixture installed ExplorerApp.
    private let previousDelegate: (any NSApplicationDelegate)?

    init(symbolicLink: Bool = false) throws {
        root = try AppKitWindowTests.temporaryRoot("PropertiesPermissions-\(UUID().uuidString)")
        url = root.appendingPathComponent("item")
        target = symbolicLink ? root.appendingPathComponent("target") : url
        do {
            try #require(FileManager.default.createFile(atPath: target.path, contents: nil, attributes: [.posixPermissions: 0o600]))
            try #require(chmod(target.path, 0o600) == 0)
            if symbolicLink { try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target) }
        } catch {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record(error) }
            throw error
        }
        let application = NSApplication.shared
        previousDelegate = application.delegate
        application.delegate = applicationDelegate
        properties = FileProperties(url: url, dateTimeFormat: .system)
        window = NSWindow(contentViewController: properties)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
    }

    func security() throws -> NSView {
        let tabs = try #require(propertiesPermissionViews(in: properties.view).compactMap { $0 as? NSTabView }.first)
        let security = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Security" })
        tabs.selectTabViewItem(security)
        return try #require(security.view)
    }

    func apply() throws -> NSButton {
        let button = try #require(propertiesPermissionViews(in: security()).compactMap { $0 as? NSButton }.first { $0.title == "Apply Permissions" })
        #expect(button.window === window && button.target === properties)
        return button
    }

    func checkbox(_ label: String) throws -> NSButton {
        try #require(propertiesPermissionViews(in: security()).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == label })
    }

    func octal() throws -> NSTextField {
        try #require(propertiesPermissionViews(in: security()).compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "POSIX permissions in octal" })
    }

    func status() throws -> String {
        try #require(properties.view.subviews.compactMap { $0 as? NSTextField }.first).stringValue
    }

    func cleanup() {
        // These fixtures start no size, comparison or checksum work, so no tasks need draining.
        properties.cancelOperations()
        window.contentViewController = nil
        window.orderOut(nil)
        window.close()
        NSApplication.shared.delegate = previousDelegate
        withExtendedLifetime(applicationDelegate) {}
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct FilePropertiesPermissionsTests {
    @Test func closedPropertiesReopensWithFreshSnapshotWhileVisibleWindowIsReused() async throws {
        let fixture = try PropertiesPermissionFixture(); defer { fixture.cleanup() }
        let suite = "PropertiesReopening-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let isolated: [String: Any] = [
            "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
            "tagNames": [String](), "tagColors": [String: Int](),
            "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
            "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
            "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
            "alwaysOpenDualPane": false, "showPreviewPane": false, DateTimeFormat.preferenceKey: "system"
        ]
        let preferences = isolated.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for (key, value) in isolated { UserDefaults.standard.set(value, forKey: key); defaults.set(value, forKey: key) }
        let previousDelegate = NSApplication.shared.delegate
        let application = ExplorerApp(operations: FileOperations(),
            prepareTagEdit: { _, _, _ in throw TagMutationFailure.unavailableMetadata })
        NSApplication.shared.delegate = application
        let controller = ExplorerWindow(layoutDefaults: defaults, standardLocations: { [] })
        controller.window?.isReleasedWhenClosed = false
        controller.window?.animationBehavior = .none
        controller.address.readFolders = { _, _ in [] }
        application.controllers = [controller]
        var opened: [FilePropertiesWindowController] = []
        defer {
            NSApplication.shared.delegate = previousDelegate
            for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            withExtendedLifetime(application) {}
        }
        @MainActor func closeWindow() async {
            var tasks = [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            if let pane = controller.companion { tasks += Array(pane.address.folderTasks.values) }
            for properties in opened { properties.close() }
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            controller.window?.delegate = nil
            controller.close()
            for task in tasks { task.cancel() }
            for task in tasks { await task.value }
            await controller.drainTagPreparation()
            application.controllers.removeAll()
        }
        do {
            controller.navigate(fixture.root)
            await controller.listingTask?.value
            try #require(controller.history.current == fixture.root)
            let selected = try #require(controller.browser.entries.first { $0.url == fixture.url })
            controller.browser.select(urls: [selected.url])
            try #require(controller.browser.selected.map(\.url) == [fixture.url])
            controller.filePreview.onShowProperties?(fixture.url)
            await controller.drainTagPreparation()
            let first = try #require(NSApplication.shared.windows.compactMap { $0.windowController as? FilePropertiesWindowController }.first { $0.properties.url == fixture.url && $0.window?.isVisible == true })
            opened.append(first)
            first.window?.isReleasedWhenClosed = false
            first.window?.animationBehavior = .none
            let firstTabs = try #require(propertiesPermissionViews(in: first.properties.view).compactMap { $0 as? NSTabView }.first)
            firstTabs.selectTabViewItem(withIdentifier: "Security")
            let firstMode = try #require(propertiesPermissionViews(in: first.properties.view).compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "POSIX permissions in octal" })
            #expect(firstMode.stringValue == "600")
            controller.filePreview.onShowProperties?(fixture.url)
            await controller.drainTagPreparation()
            #expect(NSApplication.shared.windows.filter { ($0.windowController as? FilePropertiesWindowController)?.properties.url == fixture.url && $0.isVisible }.count == 1)

            let aside = fixture.root.appendingPathComponent("original")
            try FileManager.default.moveItem(at: fixture.url, to: aside)
            try #require(FileManager.default.createFile(atPath: fixture.url.path, contents: nil, attributes: [.posixPermissions: 0o600]))
            try #require(chmod(fixture.url.path, 0o600) == 0)
            first.close()
            controller.filePreview.onShowProperties?(fixture.url)
            await controller.drainTagPreparation()
            let second = try #require(NSApplication.shared.windows.compactMap { $0.windowController as? FilePropertiesWindowController }.first { $0.properties.url == fixture.url && $0.window?.isVisible == true })
            opened.append(second)
            second.window?.isReleasedWhenClosed = false
            #expect(second !== first)
            let tabs = try #require(propertiesPermissionViews(in: second.properties.view).compactMap { $0 as? NSTabView }.first)
            tabs.selectTabViewItem(withIdentifier: "Security")
            let views = propertiesPermissionViews(in: second.properties.view)
            let read = try #require(views.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Group read permission" })
            read.performClick(nil)
            try #require(views.compactMap { $0 as? NSButton }.first { $0.title == "Apply Permissions" }).performClick(nil)
            #expect(try FilePermissionSnapshot(url: fixture.url).mode == 0o640)
            #expect(try FilePermissionSnapshot(url: aside).mode == 0o600)
        } catch { await closeWindow(); throw error }
        await closeWindow()
    }

    @Test func snapshotLoadedBeforeSameModeReplacementRefusesActualApplyControl() throws {
        let fixture = try PropertiesPermissionFixture(); defer { fixture.cleanup() }
        let octal = try fixture.octal()
        let apply = try fixture.apply()
        try #require(octal.stringValue == "600" && apply.isEnabled)
        let original = try FilePermissionSnapshot(url: fixture.url)
        let aside = fixture.root.appendingPathComponent("original")
        try FileManager.default.moveItem(at: fixture.url, to: aside)
        try #require(FileManager.default.createFile(atPath: fixture.url.path, contents: nil, attributes: [.posixPermissions: 0o600]))
        try #require(chmod(fixture.url.path, 0o600) == 0)
        let replacement = try FilePermissionSnapshot(url: fixture.url)
        try #require(replacement.mode == original.mode && replacement.inode != original.inode)

        let groupRead = try fixture.checkbox("Group read permission")
        groupRead.performClick(nil)
        #expect(groupRead.state == .on && octal.stringValue == "640")
        apply.performClick(nil)
        #expect(try fixture.status() == FilePermissionSnapshot.Failure.changedSinceSnapshot.localizedDescription)
        #expect(try FilePermissionSnapshot(url: fixture.url) == replacement)
        #expect(try FilePermissionSnapshot(url: aside).mode == original.mode)
        // A refused apply must not adopt the replacement as the next bound state.
        apply.performClick(nil)
        #expect(try fixture.status() == FilePermissionSnapshot.Failure.changedSinceSnapshot.localizedDescription)
        #expect(try FilePermissionSnapshot(url: fixture.url) == replacement)
    }

    @Test func repeatedApplyUsesCommittedStateAndCheckboxesKeepOctalAndStatusConsistent() throws {
        let fixture = try PropertiesPermissionFixture(); defer { fixture.cleanup() }
        let apply = try fixture.apply(), octal = try fixture.octal()
        let ownerRead = try fixture.checkbox("Owner read permission")
        let ownerWrite = try fixture.checkbox("Owner write permission")
        let ownerExecute = try fixture.checkbox("Owner execute permission")
        let groupRead = try fixture.checkbox("Group read permission")
        #expect(ownerRead.state == .on && ownerWrite.state == .on && ownerExecute.state == .off && groupRead.state == .off)
        groupRead.performClick(nil)
        #expect(octal.stringValue == "640")
        #expect(try FilePermissionSnapshot(url: fixture.url).mode == 0o600)
        apply.performClick(nil)
        #expect(try fixture.status() == "Permissions saved.")
        #expect(try FilePermissionSnapshot(url: fixture.url).mode == 0o640)
        #expect(groupRead.state == .on && octal.stringValue == "640")

        ownerExecute.performClick(nil)
        #expect(octal.stringValue == "740")
        apply.performClick(nil)
        #expect(try fixture.status() == "Permissions saved.")
        #expect(try FilePermissionSnapshot(url: fixture.url).mode == 0o740)
        #expect(ownerExecute.state == .on && groupRead.state == .on && octal.stringValue == "740")

        try #require(chmod(fixture.url.path, 0o600) == 0)
        apply.performClick(nil)
        #expect(try fixture.status() == FilePermissionSnapshot.Failure.changedSinceSnapshot.localizedDescription)
        #expect(try FilePermissionSnapshot(url: fixture.url).mode == 0o600)
        #expect(octal.stringValue == "740")
    }

    @Test func initialSymlinkDisablesApplyAndPermissionChecksAndRetainsLinkTab() throws {
        let fixture = try PropertiesPermissionFixture(symbolicLink: true); defer { fixture.cleanup() }
        let apply = try fixture.apply()
        #expect(!apply.isEnabled)
        #expect(try fixture.octal().stringValue == "Unavailable")
        #expect(try fixture.status() == FilePermissionSnapshot.Failure.symbolicLink.localizedDescription)
        for principal in ["Owner", "Group", "Everyone"] {
            for access in ["read", "write", "execute"] {
                #expect(try !fixture.checkbox("\(principal) \(access) permission").isEnabled)
            }
        }
        apply.performClick(nil)
        #expect(try FilePermissionSnapshot(url: fixture.target).mode == 0o600)
        let tabs = try #require(propertiesPermissionViews(in: fixture.properties.view).compactMap { $0 as? NSTabView }.first)
        #expect(tabs.tabViewItems.map(\.label) == ["General", "Security", "Details", "Link"])
    }

    @Test func symlinkReplacementRefusesApplyWithoutChangingTarget() throws {
        let fixture = try PropertiesPermissionFixture(); defer { fixture.cleanup() }
        let apply = try fixture.apply()
        let octal = try fixture.octal()
        try #require(octal.stringValue == "600" && apply.isEnabled)
        let target = fixture.root.appendingPathComponent("original")
        try FileManager.default.moveItem(at: fixture.url, to: target)
        try FileManager.default.createSymbolicLink(at: fixture.url, withDestinationURL: target)
        try fixture.checkbox("Group read permission").performClick(nil)
        apply.performClick(nil)
        #expect(try fixture.status() == POSIXError(.ELOOP).localizedDescription)
        #expect(try FilePermissionSnapshot(url: target).mode == 0o600)
        var link = stat()
        try #require(lstat(fixture.url.path, &link) == 0)
        #expect(link.st_mode & mode_t(S_IFMT) == mode_t(S_IFLNK))
    }
}
}
