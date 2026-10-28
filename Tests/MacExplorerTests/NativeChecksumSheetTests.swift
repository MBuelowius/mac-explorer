import AppKit
import ExplorerCore
import Synchronization
import Testing
@testable import MacExplorer

private enum NativeChecksumWaitError: Error {
    case deadline(String)
    case cleanedUp
}

@MainActor
private final class NativeChecksumEvent {
    private let name: String
    private(set) var count = 0
    private var pending: (Int, CheckedContinuation<Void, Error>, DispatchWorkItem)?

    init(_ name: String) { self.name = name }

    func signal() {
        count += 1
        guard let (target, continuation, deadline) = pending, count >= target else { return }
        pending = nil
        deadline.cancel()
        continuation.resume()
    }

    func wait(for target: Int = 1) async throws {
        try Task.checkCancellation()
        if count >= target { return }
        try await withCheckedThrowingContinuation { continuation in
            precondition(pending == nil)
            // Only the failure deadline uses time; successful coordination uses events.
            let deadline = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.finish(throwing: NativeChecksumWaitError.deadline(self.name))
                }
            }
            pending = (target, continuation, deadline)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: deadline)
        }
    }

    func finish(throwing error: Error = NativeChecksumWaitError.cleanedUp) {
        guard let (_, continuation, deadline) = pending else { return }
        pending = nil
        deadline.cancel()
        continuation.resume(throwing: error)
    }
}

@MainActor
private final class NativeChecksumApplication: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor
private final class NativeChecksumSheetPosition: NSObject, NSWindowDelegate {
    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        sheet.animationBehavior = .none
        return rect
    }
}

@MainActor
private final class NativeChecksumWindows {
    private struct Key: Hashable {
        let name: Notification.Name
        let window: ObjectIdentifier
    }

    let parent: NSWindow
    private let applicationDelegate = NativeChecksumApplication()
    private let sheetPosition = NativeChecksumSheetPosition()
    private let previousDelegate: (any NSApplicationDelegate)?
    private var windows: [NSWindow] = []
    private var events: [Key: NativeChecksumEvent] = [:]
    private var observers: [NSObjectProtocol] = []
    private var deliveries: [DispatchWorkItem] = []

    init() {
        let application = NSApplication.shared
        previousDelegate = application.delegate
        application.delegate = applicationDelegate
        parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.animationBehavior = .none
        parent.delegate = sheetPosition
        remember(parent)
        // AppKit provides willBeginSheet, not a didBeginSheet notification.
        for name in [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification,
                     NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let window = notification.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    guard let self, self.owns(window) else { return }
                    self.remember(window)
                    if name == NSWindow.willBeginSheetNotification {
                        // The notification precedes attachment. Inspect once beginSheet returns.
                        let delivery = DispatchWorkItem { [weak self, weak window] in
                            MainActor.assumeIsolated {
                                guard let self, let window else { return }
                                self.remember(window)
                                self.event(name, on: window).signal()
                            }
                        }
                        self.deliveries.append(delivery)
                        DispatchQueue.main.async(execute: delivery)
                    } else {
                        self.event(name, on: window).signal()
                    }
                }
            })
        }
    }

    private func owns(_ window: NSWindow) -> Bool {
        if windows.contains(where: { $0 === window }) { return true }
        var ancestor = window.sheetParent
        while let owner = ancestor {
            if owner === parent { return true }
            ancestor = owner.sheetParent
        }
        return false
    }

    private func remember(_ window: NSWindow) {
        if !windows.contains(where: { $0 === window }) {
            window.isReleasedWhenClosed = false
            windows.append(window)
        }
        for sheet in window.sheets { remember(sheet) }
    }

    func event(_ name: Notification.Name, on window: NSWindow) -> NativeChecksumEvent {
        let key = Key(name: name, window: ObjectIdentifier(window))
        if let event = events[key] { return event }
        let event = NativeChecksumEvent(name.rawValue)
        events[key] = event
        return event
    }

    func sheet(on window: NSWindow) throws -> NSWindow {
        try #require(window.sheets.count == 1)
        let sheet = try #require(window.sheets.first)
        #expect(window.attachedSheet === sheet)
        #expect(sheet.sheetParent === window)
        #expect(sheet.isSheet)
        remember(sheet)
        return sheet
    }

    func cleanup() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        deliveries.forEach { $0.cancel() }
        deliveries.removeAll()
        events.values.forEach { $0.finish() }
        remember(parent)
        for window in windows.reversed() {
            if let owner = window.sheetParent { owner.endSheet(window, returnCode: .cancel) }
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        NSApplication.shared.delegate = previousDelegate
    }
}

private enum NativeChecksumFailure: LocalizedError {
    case denied

    var errorDescription: String? {
        "Permission denied while reading " + String(repeating: "restricted directory/", count: 16)
            + "fixture.txt. Allow access to the file before retrying the checksum calculation."
    }
}

private final class NativeChecksumCalculation: Sendable {
    static let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    struct State: Sendable {
        var requests: [[URL]] = []
        var algorithms: [String] = []
        var decisions: [Bool] = []
        var reads: [URL] = []
        var cancellations = 0
    }

    let state = Mutex(State())
    let finished: NativeChecksumEvent
    private let failFirstRead: Bool
    private let returnLateResult: Bool

    @MainActor
    init(failFirstRead: Bool, returnLateResult: Bool) {
        self.failFirstRead = failFirstRead
        self.returnLateResult = returnLateResult
        finished = NativeChecksumEvent("calculation exited consent/read boundary")
    }

    func calculate(_ urls: [URL], algorithm: String, consent: ChecksumOperation.Consent,
                   phase: ChecksumOperation.Phase) async throws -> [String] {
        let attempt = state.withLock {
            $0.requests.append(urls)
            $0.algorithms.append(algorithm)
            return $0.requests.count
        }
        do {
            await phase(.awaitingDownloadConsent(urls))
            let allowed = try await consent(urls)
            state.withLock { $0.decisions.append(allowed) }
            try Task.checkCancellation()
            guard allowed else { throw ChecksumReadError.downloadDeclined }
            for url in urls {
                await phase(.calculating(url))
                try Task.checkCancellation()
                state.withLock { $0.reads.append(url) }
                #expect(try Data(contentsOf: url) == Data("abc".utf8))
            }
            if failFirstRead && attempt == 1 { throw NativeChecksumFailure.denied }
            await finished.signal()
            return urls.map { _ in Self.digest }
        } catch {
            if error is CancellationError { state.withLock { $0.cancellations += 1 } }
            await finished.signal()
            // Exercise generation invalidation even if a calculator returns after cancellation.
            if returnLateResult && error is CancellationError { return urls.map { _ in Self.digest } }
            throw error
        }
    }
}

@MainActor
private final class NativeChecksumFixture {
    let url: URL
    let calculation: NativeChecksumCalculation
    let operation: ChecksumOperation
    let windows: NativeChecksumWindows
    private let directory: URL
    private let checksum: ChecksumSheet

    init(failFirstRead: Bool = false, returnLateResult: Bool = false) throws {
        windows = NativeChecksumWindows()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("NativeChecksumSheetTests-\(UUID().uuidString)", isDirectory: true)
        url = directory.appendingPathComponent("fixture.txt")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do { try Data("abc".utf8).write(to: url) }
        catch {
            do { try FileManager.default.removeItem(at: directory) }
            catch { Issue.record(error) }
            throw error
        }
        calculation = NativeChecksumCalculation(failFirstRead: failFirstRead, returnLateResult: returnLateResult)
        operation = ChecksumOperation(calculate: calculation.calculate)
        checksum = ChecksumSheet(url: url, operation: operation)
    }

    func present() async throws -> NSWindow {
        windows.parent.orderFront(nil)
        checksum.present(on: windows.parent)
        try await windows.event(NSWindow.willBeginSheetNotification, on: windows.parent).wait()
        return try windows.sheet(on: windows.parent)
    }

    func prompt(on owner: NSWindow, attempt: Int = 1) async throws -> NSWindow {
        try await windows.event(NSWindow.willBeginSheetNotification, on: owner).wait(for: attempt)
        let prompt = try windows.sheet(on: owner)
        let content = try #require(prompt.contentView)
        #expect(nativeChecksumViews(NSTextField.self, in: content).contains { $0.stringValue == "Download Files to Calculate Checksums?" })
        #expect(nativeChecksumViews(NSTextField.self, in: content).contains { $0.stringValue.contains(url.path) })
        #expect(try nativeChecksumButton("Cancel", in: prompt).isEnabled)
        #expect(try nativeChecksumButton("Download and Calculate", in: prompt).isEnabled)
        return prompt
    }

    func cleanup() {
        operation.cancel()
        calculation.finished.finish()
        windows.cleanup()
        do { try FileManager.default.removeItem(at: directory) }
        catch { Issue.record(error) }
    }
}

@MainActor
private func nativeChecksumViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
    (view as? T).map { [$0] } ?? view.subviews.flatMap { nativeChecksumViews(type, in: $0) }
}

@MainActor
private func nativeChecksumButton(_ title: String, in window: NSWindow) throws -> NSButton {
    let content = try #require(window.contentView)
    let matches = nativeChecksumViews(NSButton.self, in: content).filter { $0.title == title }
    try #require(matches.count == 1)
    return try #require(matches.first)
}

@MainActor
private func nativeChecksumField(in window: NSWindow) throws -> NSTextField {
    let content = try #require(window.contentView)
    return try #require(nativeChecksumViews(NSTextField.self, in: content).first { $0.accessibilityLabel() == "SHA-256 checksum" })
}

@MainActor
private func expectNativeChecksumReadable(_ view: NSView, in window: NSWindow) throws {
    let content = try #require(window.contentView)
    let container = try #require(view.superview)
    content.layoutSubtreeIfNeeded()
    #expect(view.window === window)
    #expect(!view.isHiddenOrHasHiddenAncestor)
    #expect(view.bounds.width > 0 && view.bounds.height > 0)
    // AppKit lays out alignment rectangles; text-field focus insets can extend beyond them.
    let rect = view.alignmentRect(forFrame: view.bounds).insetBy(dx: 1, dy: 1)
    #expect(container.bounds.contains(view.convert(rect, to: container)))
    #expect(content.bounds.contains(view.convert(rect, to: content)))
    #expect(view.visibleRect.contains(rect))
    if let field = view as? NSTextField {
        let cell = try #require(field.cell)
        let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.bounds.width, height: 10_000))
        #expect(field.bounds.width + 1 >= needed.width)
        #expect(field.bounds.height + 1 >= needed.height)
        // Measure the entire string without truncation, independently of the cell's layout flags.
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        let text = NSAttributedString(string: field.stringValue, attributes: [
            .font: try #require(field.font), .paragraphStyle: paragraph
        ])
        let drawing = cell.drawingRect(forBounds: field.bounds)
        let required = text.boundingRect(with: NSSize(width: drawing.width, height: 10_000),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading])
        #expect(drawing.height + 1 >= required.height)
    }
}

@MainActor
private func waitForNativeChecksumTask(_ task: Task<Void, Never>) async throws {
    let finished = NativeChecksumEvent("operation task completed")
    let observation = Task { await task.value; finished.signal() }
    defer { observation.cancel(); finished.finish() }
    try await finished.wait()
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1)), .enabled(if: ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1", "Run scripts/test-appkit.sh for real sheet lifecycle checks")) @MainActor
struct NativeChecksumSheetTests {
    @Test func cancelDownloadLeavesStandaloneRetryUsableAndApprovalEnablesCopy() async throws {
        let fixture = try NativeChecksumFixture()
        defer { fixture.cleanup() }
        let sheet = try await fixture.present()
        let first = try #require(fixture.operation.task)
        let prompt = try await fixture.prompt(on: sheet)
        #expect(fixture.calculation.state.withLock { $0.reads.isEmpty })
        #expect(try !nativeChecksumButton("Copy Checksum", in: sheet).isEnabled)

        try nativeChecksumButton("Cancel", in: prompt).performClick(nil)
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: sheet).wait()
        try await waitForNativeChecksumTask(first)
        #expect(fixture.calculation.state.withLock { $0.decisions } == [false])
        #expect(fixture.calculation.state.withLock { $0.reads.isEmpty })
        #expect(prompt.sheetParent == nil)
        #expect(sheet.sheets.isEmpty)
        #expect(sheet.sheetParent === fixture.windows.parent)
        let retry = try nativeChecksumButton("Retry", in: sheet)
        #expect(retry.isEnabled && !retry.isHidden)
        try expectNativeChecksumReadable(retry, in: sheet)
        #expect(try !nativeChecksumButton("Copy Checksum", in: sheet).isEnabled)

        retry.performClick(nil)
        let second = try #require(fixture.operation.task)
        let nextPrompt = try await fixture.prompt(on: sheet, attempt: 2)
        #expect(nextPrompt !== prompt)
        #expect(fixture.calculation.state.withLock { $0.reads.isEmpty })
        try nativeChecksumButton("Download and Calculate", in: nextPrompt).performClick(nil)
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: sheet).wait(for: 2)
        try await waitForNativeChecksumTask(second)
        #expect(fixture.calculation.state.withLock { $0.requests } == [[fixture.url], [fixture.url]])
        #expect(fixture.calculation.state.withLock { $0.algorithms } == ["SHA256", "SHA256"])
        #expect(fixture.calculation.state.withLock { $0.decisions } == [false, true])
        #expect(fixture.calculation.state.withLock { $0.reads } == [fixture.url])
        let field = try nativeChecksumField(in: sheet)
        #expect(field.stringValue == NativeChecksumCalculation.digest)
        #expect(field.lineBreakMode == .byCharWrapping)
        try expectNativeChecksumReadable(field, in: sheet)
        try expectNativeChecksumReadable(try #require(field.superview), in: sheet)
        let copy = try nativeChecksumButton("Copy Checksum", in: sheet)
        #expect(copy.isEnabled)
        try expectNativeChecksumReadable(copy, in: sheet)
        #expect(retry.isHidden)
        #expect(sheet.sheets.isEmpty)
        #expect(sheet.sheetParent === fixture.windows.parent)
        try nativeChecksumButton("Done", in: sheet).performClick(nil)
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: fixture.windows.parent).wait()
        #expect(fixture.windows.parent.sheets.isEmpty)
    }

    @Test func failedApprovedReadShowsReadableErrorAndRetryRequiresFreshConsent() async throws {
        let fixture = try NativeChecksumFixture(failFirstRead: true)
        defer { fixture.cleanup() }
        let sheet = try await fixture.present()
        let first = try #require(fixture.operation.task)
        let prompt = try await fixture.prompt(on: sheet)
        try nativeChecksumButton("Download and Calculate", in: prompt).performClick(nil)
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: sheet).wait()
        try await waitForNativeChecksumTask(first)
        #expect(fixture.calculation.state.withLock { $0.reads } == [fixture.url])
        #expect(try !nativeChecksumButton("Copy Checksum", in: sheet).isEnabled)
        let content = try #require(sheet.contentView)
        let error = try #require(nativeChecksumViews(NSTextField.self, in: content).first {
            $0.stringValue == NativeChecksumFailure.denied.localizedDescription
        })
        try expectNativeChecksumReadable(error, in: sheet)
        let retry = try nativeChecksumButton("Retry", in: sheet)
        #expect(retry.isEnabled && !retry.isHidden)
        try expectNativeChecksumReadable(retry, in: sheet)
        try expectNativeChecksumReadable(try #require(retry.superview), in: sheet)

        retry.performClick(nil)
        let second = try #require(fixture.operation.task)
        let nextPrompt = try await fixture.prompt(on: sheet, attempt: 2)
        #expect(nextPrompt !== prompt)
        #expect(fixture.calculation.state.withLock { $0.requests } == [[fixture.url], [fixture.url]])
        #expect(fixture.calculation.state.withLock { $0.reads } == [fixture.url])
        #expect(try nativeChecksumField(in: sheet).stringValue.isEmpty)
        try nativeChecksumButton("Cancel", in: nextPrompt).performClick(nil)
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: sheet).wait(for: 2)
        try await waitForNativeChecksumTask(second)
        #expect(fixture.calculation.state.withLock { $0.decisions } == [true, false])
        #expect(fixture.calculation.state.withLock { $0.reads } == [fixture.url])
        #expect(retry.isEnabled && !retry.isHidden)
        #expect(try !nativeChecksumButton("Copy Checksum", in: sheet).isEnabled)
        #expect(sheet.sheets.isEmpty)
    }

    @Test func closingActualParentDismissesNestedConsentAndSuppressesLateResult() async throws {
        let fixture = try NativeChecksumFixture(returnLateResult: true)
        defer { fixture.cleanup() }
        let sheet = try await fixture.present()
        let pending = try #require(fixture.operation.task)
        let prompt = try await fixture.prompt(on: sheet)
        let field = try nativeChecksumField(in: sheet)
        let copy = try nativeChecksumButton("Copy Checksum", in: sheet)
        let retry = try nativeChecksumButton("Retry", in: sheet)
        #expect(prompt.sheetParent === sheet && sheet.sheetParent === fixture.windows.parent)
        #expect(fixture.calculation.state.withLock { $0.reads.isEmpty })

        fixture.windows.parent.close()
        try await fixture.windows.event(NSWindow.willCloseNotification, on: fixture.windows.parent).wait()
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: sheet).wait()
        // UI completion is deliberately suppressed on cancellation; observe the calculator and task instead.
        try await fixture.calculation.finished.wait()
        try await waitForNativeChecksumTask(pending)
        #expect(fixture.calculation.state.withLock { $0.cancellations } == 1)
        #expect(fixture.calculation.state.withLock { $0.decisions.isEmpty && $0.reads.isEmpty })
        #expect(fixture.operation.task == nil)
        #expect(!fixture.windows.parent.isVisible)
        #expect(prompt.sheetParent == nil && !prompt.isVisible)
        #expect(sheet.sheets.isEmpty)
        #expect(field.stringValue.isEmpty)
        #expect(!copy.isEnabled && retry.isHidden)
        try await fixture.windows.event(NSWindow.didEndSheetNotification, on: fixture.windows.parent).wait()
        #expect(fixture.windows.parent.sheets.isEmpty)
        #expect(sheet.sheetParent == nil && !sheet.isVisible)
    }
}
}
