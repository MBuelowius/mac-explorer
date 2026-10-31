import AppKit
@testable import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private final class PropertiesDateWindow: NSWindow {
    var surfaceVisible = true
    var surfaceOccluded = false
    var surfaceMinimized = false
    override var isVisible: Bool { surfaceVisible }
    override var isMiniaturized: Bool { surfaceMinimized }
    override var occlusionState: NSWindow.OcclusionState { surfaceOccluded ? [] : .visible }
}

@MainActor
private func propertiesDateViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { propertiesDateViews($0) }
}

@MainActor
private func propertiesDateFields(_ properties: FileProperties) throws -> [String: NSTextField] {
    let tabs = try #require(properties.view.subviews.compactMap { $0 as? NSTabView }.first)
    var fields: [String: NSTextField] = [:]
    for item in tabs.tabViewItems {
        for field in propertiesDateViews(try #require(item.view)).compactMap({ $0 as? NSTextField }) {
            if let name = field.accessibilityLabel(), ["Created", "Modified", "Accessed"].contains(name) {
                fields[name] = field
            }
        }
    }
    return fields
}

extension AppKitWindowTests {
@Suite @MainActor
struct PropertiesDateFormatTests {
    @Test(arguments: DateTimeFormat.allCases)
    func constructorChoiceAndPreloadChangesUseCapturedDates(format: DateTimeFormat) async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("Dates")).first)
            let now = entry.modified.addingTimeInterval(5)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 3600)!)
            var reads = 0
            let properties = FileProperties(url: entry.url, dateTimeFormat: format, dateRenderer: renderer, dateNow: { now }, readDetails: { _ in
                reads += 1
                var details = URLResourceValues()
                details.contentAccessDate = now.addingTimeInterval(-2)
                return details
            })
            defer { properties.cancelOperations() }
            #expect(!properties.isViewLoaded && reads == 0)
            properties.loadViewIfNeeded()
            let fields = try propertiesDateFields(properties)
            let tabs = try #require(properties.view.subviews.compactMap { $0 as? NSTabView }.first)
            let general = try #require(tabs.tabViewItems.first { $0.label == "General" }?.view)
            let details = try #require(tabs.tabViewItems.first { $0.label == "Details" }?.view)
            #expect(fields["Created"]?.isDescendant(of: general) == true)
            #expect(fields["Modified"]?.isDescendant(of: general) == true)
            #expect(fields["Accessed"]?.isDescendant(of: details) == true)
            let snapshot = renderer.snapshot(format: format, now: now)
            #expect(fields["Created"]?.stringValue == snapshot.string(from: entry.created))
            #expect(fields["Modified"]?.stringValue == snapshot.string(from: entry.modified))
            #expect(fields["Accessed"]?.stringValue == snapshot.string(from: now.addingTimeInterval(-2)))
            if format == .application { #expect(fields["Modified"]?.stringValue == "5 seconds ago") }
            if format == .universal { #expect(fields["Modified"]?.stringValue.count == 19) }
            #expect(reads == 1 && !properties.dateClockIsRunning)
            let changedBeforeLoad = FileProperties(url: entry.url, dateTimeFormat: .application, dateRenderer: renderer, dateNow: { now }, readDetails: { _ in URLResourceValues() })
            defer { changedBeforeLoad.cancelOperations() }
            changedBeforeLoad.setDateTimeFormat(format)
            #expect(!changedBeforeLoad.isViewLoaded)
            #expect(try propertiesDateFields(changedBeforeLoad)["Modified"]?.stringValue == snapshot.string(from: entry.modified))
        }
    }

    @Test(arguments: ["missing", "sentinel", "error"])
    func missingAccessAndPartialMetadataStayMissingAfterFormatChanges(state: String) async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("Partial")).first)
            var reads = 0
            let properties = FileProperties(url: entry.url, readDetails: { _ in
                reads += 1
                if state == "error" { throw CocoaError(.fileReadNoPermission) }
                var details = URLResourceValues()
                if state == "sentinel" { details.contentAccessDate = .distantPast }
                return details
            })
            defer { properties.cancelOperations() }
            let fields = try propertiesDateFields(properties)
            let status = try #require(properties.view.subviews.compactMap { $0 as? NSTextField }.first)
            let message = status.stringValue
            try FileManager.default.removeItem(at: entry.url)
            for format in DateTimeFormat.allCases {
                properties.setDateTimeFormat(format)
                #expect(!fields["Created"]!.stringValue.isEmpty)
                #expect(!fields["Modified"]!.stringValue.isEmpty)
                if state == "sentinel" {
                    #expect(fields["Accessed"]?.stringValue == "" && fields["Accessed"]?.toolTip == "")
                } else { #expect(fields["Accessed"] == nil) }
                #expect(status.stringValue == message)
            }
            #expect(reads == 1)
            #expect((state == "error") == !message.isEmpty)
        }
    }

    @Test func settingsReachRetainedWindowsIncludingCompanionWithoutReadingReplacedFiles() async throws {
        try await withDetailsWidthFixture { fixture in
            UserDefaults.standard.set("system", forKey: DateTimeFormat.preferenceKey)
            fixture.defaults.set("universal", forKey: DateTimeFormat.preferenceKey)
            let folder = fixture.root.appendingPathComponent("Retained")
            let entries = try fixture.entries(in: folder)
            let read: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: entries, finished: true, skipped: 0))
            }
            var opened: [FilePropertiesWindowController] = []
            var owners: [ExplorerWindow] = []
            defer {
                for controller in opened {
                    controller.properties.cancelOperations()
                    controller.window?.contentViewController = nil
                    controller.close()
                }
            }
            for index in 0..<2 {
                let owner = fixture.window(readDirectory: read)
                owners.append(owner)
                owner.navigate(folder)
                await owner.listingTask?.value
                if index == 1 {
                    owner.openCompanion(.folder(folder), readDirectory: read)
                    let pane = try #require(owner.companion)
                    pane.address.readFolders = { _, _ in [] }
                    await pane.task?.value
                    pane.browser.select(urls: [entries[index].url])
                    pane.activate?()
                    owner.showProperties(nil)
                    await owner.drainTagPreparation()
                } else {
                    owner.browser.select(urls: [entries[index].url])
                    owner.filePreview.onShowProperties?(entries[index].url)
                    await owner.drainTagPreparation()
                }
                let controller = try #require(NSApp.windows.compactMap { $0.windowController as? FilePropertiesWindowController }.first {
                    $0.properties.url == entries[index].url && $0.window?.isVisible == true
                })
                controller.window?.isReleasedWhenClosed = false
                controller.window?.animationBehavior = .none
                opened.append(controller)
                #expect(controller.properties.dateTimeFormat == .universal)
                let fields = try propertiesDateFields(controller.properties)
                #expect(fields["Modified"]?.stringValue.count == 19)
                let captured = fields["Modified"]?.stringValue
                try FileManager.default.moveItem(at: entries[index].url, to: folder.appendingPathComponent("Aside\(index)"))
                owner.filePreview.onShowProperties?(entries[index].url)
                await owner.drainTagPreparation()
                #expect(controller.window?.isVisible == true)
                #expect(NSApp.windows.filter { ($0.windowController as? FilePropertiesWindowController)?.properties.url == entries[index].url && $0.isVisible }.count == 1)
                fixture.defaults.set("system", forKey: DateTimeFormat.preferenceKey)
                owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "explorerIconSize")
                #expect(controller.properties.dateTimeFormat == .universal)
                #expect(fields["Modified"]?.stringValue == captured)
                owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DateTimeFormat.preferenceKey)
                #expect(controller.properties.dateTimeFormat == .system)
                #expect(fields["Modified"]?.stringValue != captured)
                fixture.defaults.set("universal", forKey: DateTimeFormat.preferenceKey)
                owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DateTimeFormat.preferenceKey)
                #expect(fields["Modified"]?.stringValue == captured)
            }
            fixture.defaults.set("system", forKey: DateTimeFormat.preferenceKey)
            fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: DateTimeFormat.preferenceKey)
            #expect(opened.allSatisfy { $0.properties.dateTimeFormat == .system })
            #expect(owners.count == 2 && opened.count == 2)
        }
    }

    @Test func unavailableEntryNeverInventsTimestampRows() async throws {
        try await withDetailsWidthFixture { fixture in
            var reads = 0
            let properties = FileProperties(url: fixture.root.appendingPathComponent("Absent"), readDetails: { _ in
                reads += 1
                return URLResourceValues()
            })
            defer { properties.cancelOperations() }
            #expect(try propertiesDateFields(properties).isEmpty)
            let status = try #require(properties.view.subviews.compactMap { $0 as? NSTextField }.first)
            let error = status.stringValue
            #expect(!error.isEmpty)
            for format in DateTimeFormat.allCases { properties.setDateTimeFormat(format) }
            #expect(try propertiesDateFields(properties).isEmpty)
            #expect(status.stringValue == error && reads == 0 && !properties.dateClockIsRunning)
        }
    }

    @Test func formattingPreservesTabsScrollEditsHashComparisonSizeAndStatus() async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("State")).first)
            let properties = FileProperties(url: entry.url, dateTimeFormat: .system)
            let window = NSWindow(contentViewController: properties)
            window.isReleasedWhenClosed = false
            defer { properties.cancelOperations(); window.contentViewController = nil; window.close() }
            window.setContentSize(NSSize(width: 520, height: 420))
            let tabs = try #require(properties.view.subviews.compactMap { $0 as? NSTabView }.first)
            let all = tabs.tabViewItems.flatMap { item in item.view.map { propertiesDateViews($0) } ?? [] }
            let mode = try #require(all.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "POSIX permissions in octal" })
            mode.stringValue = "71x"
            let expected = try #require(all.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Expected checksum" })
            expected.stringValue = "abcdef"
            let rows = all.compactMap { $0 as? PropertiesHashRow }
            try #require(!rows.isEmpty)
            for row in rows { row.setComparisonFile(entry.url); row.compare("invalid") }
            let strings = all.compactMap { $0 as? NSTextField }.map { ($0, $0.stringValue) }
            let buttons = all.compactMap { $0 as? NSButton }.map { ($0, $0.isEnabled, $0.state) }
            tabs.selectTabViewItem(withIdentifier: "Hashes")
            properties.view.layoutSubtreeIfNeeded()
            let scroll = try #require(tabs.selectedTabViewItem?.view as? NSScrollView)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 20))
            let origin = scroll.contentView.bounds.origin
            try #require(window.makeFirstResponder(expected))
            let editor = try #require(expected.currentEditor() as? NSTextView)
            editor.setSelectedRange(NSRange(location: 1, length: 3))
            let selected = editor.selectedRange()
            try FileManager.default.removeItem(at: entry.url)
            for format in [DateTimeFormat.universal, .application, .system] { properties.setDateTimeFormat(format) }
            #expect(tabs.selectedTabViewItem?.identifier as? String == "Hashes")
            #expect(scroll.contentView.bounds.origin == origin)
            #expect(editor.selectedRange() == selected)
            #expect(mode.stringValue == "71x" && expected.stringValue == "abcdef")
            for (field, string) in strings where !["Created", "Modified", "Accessed"].contains(field.accessibilityLabel() ?? "") {
                #expect(field.stringValue == string)
            }
            for (button, enabled, state) in buttons { #expect(button.isEnabled == enabled && button.state == state) }
        }
    }

    @Test func clockStopsOnVisibilityCancellationAndCloseRejectingOldGenerations() async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("Clock")).first)
            var now = entry.modified.addingTimeInterval(5)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let properties = FileProperties(url: entry.url, dateRenderer: renderer, dateNow: { now })
            let window = PropertiesDateWindow(contentViewController: properties)
            window.isReleasedWhenClosed = false
            defer { properties.cancelOperations(); window.contentViewController = nil; window.close() }
            properties.viewDidAppear()
            let fields = try propertiesDateFields(properties)
            let first = try #require(properties.dateClockGeneration)
            now = now.addingTimeInterval(1)
            properties.dateClockTick(generation: first)
            #expect(fields["Modified"]?.stringValue == "6 seconds ago")
            for state in ["hidden", "occluded", "minimized"] {
                window.surfaceVisible = state != "hidden"
                window.surfaceOccluded = state == "occluded"
                window.surfaceMinimized = state == "minimized"
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                #expect(!properties.dateClockIsRunning)
                window.surfaceVisible = true; window.surfaceOccluded = false; window.surfaceMinimized = false
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                #expect(properties.dateClockIsRunning)
            }
            properties.view.isHidden = true
            #expect(!properties.dateClockIsRunning)
            properties.view.isHidden = false
            #expect(properties.dateClockIsRunning)
            for stop in ["cancel", "disappear", "close"] {
                let generation = try #require(properties.dateClockGeneration)
                if stop == "cancel" { properties.cancelOperations() }
                else if stop == "disappear" { properties.viewDidDisappear() }
                else { NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window) }
                #expect(!properties.dateClockIsRunning)
                let text = fields["Modified"]?.stringValue
                now = now.addingTimeInterval(10)
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                properties.dateClockTick(generation: generation)
                #expect(!properties.dateClockIsRunning && fields["Modified"]?.stringValue == text)
                properties.viewDidAppear()
                #expect(properties.dateClockIsRunning)
                let refreshed = fields["Modified"]?.stringValue
                now = now.addingTimeInterval(1)
                properties.dateClockTick(generation: generation)
                #expect(fields["Modified"]?.stringValue == refreshed)
            }
            for format in [DateTimeFormat.system, .universal] {
                properties.setDateTimeFormat(format)
                #expect(!properties.dateClockIsRunning)
                properties.viewDidAppear()
                #expect(!properties.dateClockIsRunning)
            }
        }
    }

    @Test(arguments: [DateTimeFormat.application, .system])
    func detachedClockStopsImmediatelyAndControllerReleasesAfterAppKitDrain(format: DateTimeFormat) async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("Lifetime")).first)
            weak var released: FileProperties?
            do {
                let properties = FileProperties(url: entry.url, dateTimeFormat: format)
                let window = PropertiesDateWindow(contentViewController: properties)
                window.isReleasedWhenClosed = false
                properties.viewDidAppear()
                #expect(properties.dateClockIsRunning == (format == .application))
                released = properties
                window.contentViewController = nil
                #expect(!properties.dateClockIsRunning)
                window.close()
            }
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(released == nil)
        }
    }
}
}

extension AppKitWindowTests.PropertiesDateFormatTests {
    @Test func actualDatesKeepTheirCapturedValuesAfterTheBackingPathIsReplaced() async throws {
        try await withDetailsWidthFixture { fixture in
            let url = try fixture.folder("ActualDateCapture").appendingPathComponent("source.txt")
            try #require(FileManager.default.createFile(atPath: url.path, contents: Data("Original".utf8)))
            let modified = try #require(ISO8601DateFormatter().date(from: "2001-02-03T04:05:06+05:30"))
            let created = try #require(ISO8601DateFormatter().date(from: "2000-01-02T08:00:00Z"))
            try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified], ofItemAtPath: url.path)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            #expect(attributes[.creationDate] as? Date == created)
            #expect(attributes[.modificationDate] as? Date == modified)
            let entry = try FileEntry(url: url)
            let captured = entry
            #expect(captured.created != captured.modified)
            let locale = Locale(identifier: "en_US_POSIX")
            let zone = try #require(TimeZone(identifier: "Asia/Kolkata"))
            let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
            let now = Date(timeIntervalSince1970: 2_000_000_000)
            var reads = 0
            var accessed: Date?
            let properties = FileProperties(url: entry.url, dateTimeFormat: .universal, dateRenderer: renderer, dateNow: { now }, readDetails: { url in
                reads += 1
                let values = try url.resourceValues(forKeys: [.contentAccessDateKey])
                accessed = values.contentAccessDate
                return values
            })
            defer { properties.cancelOperations() }
            let fields = try propertiesDateFields(properties)
            #expect(fields["Modified"]?.stringValue == "2001-02-03 04:05:06")
            #expect(reads == 1)
            let aside = entry.url.deletingLastPathComponent().appendingPathComponent("CapturedOriginal.txt")
            try FileManager.default.moveItem(at: entry.url, to: aside)
            try #require(FileManager.default.createFile(atPath: entry.url.path, contents: Data("Replacement".utf8)))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_500_000_000)], ofItemAtPath: entry.url.path)
            let replacement = try FileManager.default.attributesOfItem(atPath: entry.url.path)
            #expect(replacement[.modificationDate] as? Date != captured.modified)
            for format in [DateTimeFormat.system, .application, .universal] {
                properties.setDateTimeFormat(format)
                let expected = DateFormatter()
                expected.locale = locale
                expected.timeZone = zone
                switch format {
                case .application: expected.dateStyle = .full; expected.timeStyle = .none
                case .system: expected.dateStyle = .short; expected.timeStyle = .short
                case .universal:
                    expected.calendar = Calendar(identifier: .gregorian)
                    expected.dateFormat = "yyyy-MM-dd HH:mm:ss"
                }
                for (name, date) in [("Created", captured.created), ("Modified", captured.modified)] {
                    #expect(fields[name]?.stringValue == expected.string(from: date))
                    #expect(fields[name]?.toolTip == expected.string(from: date))
                }
                if let accessed { #expect(fields["Accessed"]?.stringValue == expected.string(from: accessed)) }
                else { #expect(fields["Accessed"] == nil) }
                #expect(reads == 1)
            }
        }
    }
}

extension AppKitWindowTests.PropertiesDateFormatTests {
    @Test func activeDateSelectionTracksFormatAndClockChanges() async throws {
        try await withDetailsWidthFixture { fixture in
            let entry = try #require(fixture.entries(in: fixture.root.appendingPathComponent("SelectedDate")).first)
            var now = entry.modified.addingTimeInterval(5)
            let renderer = DateLabelRenderer(locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let properties = FileProperties(url: entry.url, dateTimeFormat: .system, dateRenderer: renderer, dateNow: { now })
            let window = PropertiesDateWindow(contentViewController: properties)
            window.isReleasedWhenClosed = false
            defer { properties.cancelOperations(); window.contentViewController = nil; window.close() }
            window.setContentSize(NSSize(width: 560, height: 700))
            properties.view.layoutSubtreeIfNeeded()
            properties.viewDidAppear()
            let field = try #require(propertiesDateFields(properties)["Modified"])
            try #require(window.makeFirstResponder(field))
            field.selectText(nil)
            let editor = try #require(field.currentEditor() as? NSTextView)
            let selected = NSRange(location: 1, length: 3)
            editor.setSelectedRange(selected)
            properties.setDateTimeFormat(.universal)
            #expect(editor.string == renderer.snapshot(format: .universal, now: now).string(from: entry.modified))
            #expect(editor.string == field.stringValue && editor.selectedRange() == selected)
            properties.setDateTimeFormat(.application)
            let generation = try #require(properties.dateClockGeneration)
            now = now.addingTimeInterval(1)
            properties.dateClockTick(generation: generation)
            #expect(editor.string == "6 seconds ago")
            #expect(editor.string == field.stringValue && editor.selectedRange() == selected)
        }
    }
}
