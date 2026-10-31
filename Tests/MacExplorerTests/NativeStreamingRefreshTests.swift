import AppKit
import Synchronization
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private actor NativeRefreshSignal {
    private var signalled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if !signalled { await withCheckedContinuation { waiters.append($0) } }
    }
    func signal() {
        signalled = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

private final class NativeRefreshProbe: Sendable {
    private struct State: Sendable {
        var armed = false
        var partial: DirectorySnapshot?
    }
    private let state = Mutex(State())
    let captured = NativeRefreshSignal()
    let allowDelivery = NativeRefreshSignal()
    let delivered = NativeRefreshSignal()
    let allowCompletion = NativeRefreshSignal()

    func arm() { state.withLock { $0.armed = true } }
    var partial: DirectorySnapshot? { state.withLock { $0.partial } }
    var operation: DirectoryReadOperation {
        { folder, options, receive in
            try await DirectoryReader().read(folder, options: options) { snapshot in
                let pause = self.state.withLock { state in
                    guard state.armed, !snapshot.finished else { return false }
                    state.armed = false
                    state.partial = snapshot
                    return true
                }
                if pause {
                    await self.captured.signal()
                    await self.allowDelivery.wait()
                }
                await receive(snapshot)
                if pause {
                    await self.delivered.signal()
                    await self.allowCompletion.wait()
                }
            }
        }
    }
    func release() async {
        await allowDelivery.signal()
        await allowCompletion.signal()
    }
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct NativeStreamingRefreshTests {
    private func text(_ view: NSView) -> [String] {
        (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(text)
    }

    @Test(arguments: [false, true])
    func actualDirectoryReaderRetainsLateSelectionDuringRefresh(_ secondary: Bool) async throws {
        let fixture = try DetailsWidthFixture()
        let probe = NativeRefreshProbe()
        do {
            UserDefaults.standard.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            let folder = try fixture.folder("NativeStreaming")
            for index in 0..<300 {
                try Data("Owned native refresh fixture\n".utf8).write(to:
                    folder.appendingPathComponent(String(format: "File%03d.txt", index)))
            }
            let owner = fixture.window(
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                readDirectory: probe.operation)
            owner.navigate(folder)
            await owner.listingTask?.value
            if secondary {
                owner.openCompanion(.folder(folder), readDirectory: probe.operation)
                owner.companion?.address.readFolders = { _, _ in [] }
                await owner.companion?.task?.value
            }
            let pane = secondary ? try #require(owner.companion) : nil
            let browser = pane?.browser ?? owner.browser
            let accepted = browser.entries
            #expect(accepted.count == 300)
            probe.arm()
            if let pane { pane.refresh() } else { owner.refresh(nil) }
            await probe.captured.wait()
            let partial = try #require(probe.partial)
            #expect(!partial.finished && partial.entries.count == 250)
            let partialIDs = Set(partial.entries.map(\.id))
            let late = try #require(accepted.first { !partialIDs.contains($0.id) })
            browser.select(urls: [late.url])
            owner.secondaryIsActive = secondary
            owner.togglePreviewPane(nil)
            owner.inspector.update([late])
            let inspector = text(owner.inspector.view)
            let preview = text(owner.filePreview.view)
            #expect(inspector.contains { $0.contains(late.name) })
            var notifications: [[FileEntry]] = []
            let original = browser.selectionChanged
            browser.selectionChanged = { selection in
                notifications.append(selection)
                original?(selection)
            }
            await probe.allowDelivery.signal()
            await probe.delivered.wait()
            #expect(browser.entries == accepted)
            #expect(browser.selected == [late])
            #expect(notifications.isEmpty)
            #expect(text(owner.inspector.view) == inspector)
            #expect(text(owner.filePreview.view) == preview)
            #expect(owner.secondaryIsActive == secondary)
            await probe.allowCompletion.signal()
            await (pane?.task ?? owner.listingTask)?.value
            #expect(browser.entries == accepted)
            #expect(browser.selected == [late])
            #expect(notifications.isEmpty)
            #expect(owner.secondaryIsActive == secondary)
        } catch {
            await probe.release()
            await fixture.cleanup()
            throw error
        }
        await probe.release()
        await fixture.cleanup()
    }
}
}
