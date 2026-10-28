import AppKit
import ExplorerCore
import Synchronization
import Testing
@testable import MacExplorer

@MainActor
private final class ChecksumPrompts {
    var urls: [[URL]] = []
    var replies: [@MainActor (Bool) -> Void] = []
    var dismissals = 0
    private var expectedCount = 0
    private var arrival: CheckedContinuation<Void, Never>?

    func present(_ urls: [URL], window: NSWindow?, reply: @escaping @MainActor (Bool) -> Void) -> (@MainActor () -> Void) {
        self.urls.append(urls); replies.append(reply)
        if self.urls.count >= expectedCount { arrival?.resume(); arrival = nil }
        return { [weak self] in self?.dismissals += 1 }
    }
    func waitForCount(_ count: Int) async {
        expectedCount = count
        if urls.count < count { await withCheckedContinuation { arrival = $0 } }
    }
}

private actor ChecksumReadPause {
    private var arrived = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var continuation: CheckedContinuation<Void, Never>?

    func pause() async {
        arrived = true; arrival?.resume(); arrival = nil
        if !released { await withCheckedContinuation { continuation = $0 } }
    }
    func waitForArrival() async {
        if !arrived { await withCheckedContinuation { arrival = $0 } }
    }
    func release() {
        released = true; continuation?.resume(); continuation = nil
    }
}

private final class ChecksumReads: Sendable {
    struct State: Sendable {
        var requests: [[URL]] = []
        var reads: [URL] = []
        var fail = false
    }
    let state = Mutex(State())

    func calculate(_ urls: [URL], algorithm: String, consent: ChecksumOperation.Consent, phase: ChecksumOperation.Phase) async throws -> [String] {
        state.withLock { $0.requests.append(urls) }
        await phase(.awaitingDownloadConsent(urls))
        guard try await consent(urls) else { throw ChecksumReadError.downloadDeclined }
        try Task.checkCancellation()
        if state.withLock({ $0.fail }) { throw CocoaError(.fileReadUnknown) }
        state.withLock { $0.reads.append(contentsOf: urls) }
        return urls.map { "checksum-\($0.lastPathComponent)" }
    }
}

@MainActor
private func checksumButton(_ title: String, in view: NSView) throws -> NSButton {
    func buttons(_ view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
    }
    return try #require(buttons(view).first { $0.title == title })
}

@Suite(.serialized) @MainActor
struct ChecksumConsentTests {
    private let source = URL(fileURLWithPath: "/checksum-fixture/source")
    private let comparison = URL(fileURLWithPath: "/checksum-fixture/comparison")

    @Test func comparisonPickerDoesNotDownloadSelectedICloudContents() {
        let panel = FileProperties.checksumComparisonPanel()
        #expect(!panel.canDownloadUbiquitousContents)
        #expect(!panel.canChooseDirectories)
        #expect(!panel.allowsMultipleSelection)
    }

    @Test func openingRowsAndSelectingComparisonFilesDoNotStartChecksums() throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        let row = PropertiesHashRow(url: source, algorithm: .sha256, operation: operation)
        row.setComparisonFile(comparison)
        #expect(operation.task == nil)
        #expect(reads.state.withLock { $0.requests.isEmpty && $0.reads.isEmpty })
        #expect(prompts.urls.isEmpty)
        #expect(try checksumButton("Compute", in: row).isEnabled)
        #expect(try checksumButton("Compare File", in: row).isEnabled)
        #expect(try !checksumButton("Cancel", in: row).isEnabled)
    }

    @Test func decliningComparisonRestoresControlsAndComputeUsesOnlySource() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        let row = PropertiesHashRow(url: source, algorithm: .sha256, operation: operation)
        row.setComparisonFile(comparison)
        try checksumButton("Compare File", in: row).performClick(nil)
        let first = try #require(operation.task)
        await prompts.waitForCount(1)
        #expect(prompts.urls == [[source, comparison]])
        #expect(reads.state.withLock { $0.reads.isEmpty })
        prompts.replies[0](false)
        await first.value
        #expect(try checksumButton("Compute", in: row).isEnabled)
        #expect(try checksumButton("Compare File", in: row).isEnabled)
        #expect(try !checksumButton("Copy", in: row).isEnabled)
        #expect(reads.state.withLock { $0.reads.isEmpty })

        try checksumButton("Compute", in: row).performClick(nil)
        let second = try #require(operation.task)
        await prompts.waitForCount(2)
        #expect(prompts.urls[1] == [source])
        prompts.replies[1](true)
        await second.value
        #expect(reads.state.withLock { $0.reads } == [source])
        #expect(try checksumButton("Copy", in: row).isEnabled)
    }

    @Test func reselectionInvalidatesOldConsentWithoutRestartingWork() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        let row = PropertiesHashRow(url: source, algorithm: .sha256, operation: operation)
        row.setComparisonFile(comparison)
        try checksumButton("Compare File", in: row).performClick(nil)
        let old = try #require(operation.task)
        await prompts.waitForCount(1)
        let replacement = URL(fileURLWithPath: "/checksum-fixture/replacement")
        row.setComparisonFile(replacement)
        #expect(prompts.dismissals == 1)
        prompts.replies[0](true)
        await old.value
        #expect(reads.state.withLock { $0.reads.isEmpty })
        #expect(operation.task == nil)

        try checksumButton("Compare File", in: row).performClick(nil)
        let current = try #require(operation.task)
        await prompts.waitForCount(2)
        #expect(prompts.urls[1] == [source, replacement])
        prompts.replies[0](true)
        #expect(reads.state.withLock { $0.reads.isEmpty })
        prompts.replies[1](true)
        await current.value
        #expect(reads.state.withLock { $0.reads } == [source, replacement])
        #expect(try checksumButton("Copy", in: row).isEnabled)
    }

    @Test func cancelButtonRejectsLateConsentAndAllowsRetry() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        let row = PropertiesHashRow(url: source, algorithm: .sha256, operation: operation)
        try checksumButton("Compute", in: row).performClick(nil)
        let old = try #require(operation.task)
        await prompts.waitForCount(1)
        try checksumButton("Cancel", in: row).performClick(nil)
        prompts.replies[0](true)
        await old.value
        #expect(prompts.dismissals == 1)
        #expect(reads.state.withLock { $0.reads.isEmpty })
        #expect(try checksumButton("Compute", in: row).isEnabled)
        #expect(try !checksumButton("Cancel", in: row).isEnabled)
        try checksumButton("Compute", in: row).performClick(nil)
        let retry = try #require(operation.task)
        await prompts.waitForCount(2)
        prompts.replies[1](true)
        await retry.value
        #expect(reads.state.withLock { $0.reads } == [source])
    }

    @Test func failureRestoresRowAndRetryRequestsFreshConsent() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        reads.state.withLock { $0.fail = true }
        let operation = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        let row = PropertiesHashRow(url: source, algorithm: .sha256, operation: operation)
        try checksumButton("Compute", in: row).performClick(nil)
        let failed = try #require(operation.task)
        await prompts.waitForCount(1)
        prompts.replies[0](true)
        await failed.value
        #expect(try checksumButton("Compute", in: row).isEnabled)
        #expect(try !checksumButton("Copy", in: row).isEnabled)
        reads.state.withLock { $0.fail = false }
        try checksumButton("Compute", in: row).performClick(nil)
        let retry = try #require(operation.task)
        await prompts.waitForCount(2)
        prompts.replies[1](true)
        await retry.value
        #expect(prompts.urls == [[source], [source]])
        #expect(reads.state.withLock { $0.reads } == [source])
        #expect(try checksumButton("Copy", in: row).isEnabled)
    }

    @Test func closingOwnerInvalidatesConsentBeforeAnyRead() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        var completions = 0
        operation.start(urls: [source], algorithm: "SHA256", window: window, update: { _ in }, completion: { _ in completions += 1 })
        let old = try #require(operation.task)
        await prompts.waitForCount(1)
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
        prompts.replies[0](true)
        await old.value
        #expect(prompts.dismissals == 1)
        #expect(reads.state.withLock { $0.reads.isEmpty })
        #expect(completions == 0)
        #expect(operation.task == nil)
    }

    @Test func standaloneSHA256UsesConsentAndDoesNotCacheApprovalOnRetry() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: { urls, algorithm, consent, phase in
            #expect(algorithm == "SHA256")
            return try await reads.calculate(urls, algorithm: algorithm, consent: consent, phase: phase)
        }, presentConsent: prompts.present)
        let sheet = ChecksumSheet(url: source, operation: operation)
        #expect(operation.task == nil)
        sheet.calculate()
        let declined = try #require(operation.task)
        await prompts.waitForCount(1)
        #expect(reads.state.withLock { $0.reads.isEmpty })
        prompts.replies[0](false)
        await declined.value
        #expect(reads.state.withLock { $0.reads.isEmpty })
        sheet.calculate()
        let retry = try #require(operation.task)
        await prompts.waitForCount(2)
        #expect(prompts.urls == [[source], [source]])
        prompts.replies[1](true)
        await retry.value
        #expect(reads.state.withLock { $0.reads } == [source])
    }

    @Test func cancellationWhileWaitingSuppressesLateResult() async throws {
        let pause = ChecksumReadPause(), prompts = ChecksumPrompts()
        let reads = ChecksumReads()
        let operation = ChecksumOperation(calculate: { urls, _, consent, phase in
            guard try await consent(urls) else { throw ChecksumReadError.downloadDeclined }
            await phase(.waitingForDownload(urls[0]))
            await pause.pause()
            try Task.checkCancellation()
            reads.state.withLock { $0.reads.append(contentsOf: urls) }
            return ["late"]
        }, presentConsent: prompts.present)
        var completions = 0
        var phases: [FileChecksum.Phase] = []
        operation.start(urls: [source], algorithm: "SHA256", window: nil, update: { phases.append($0) }, completion: { _ in completions += 1 })
        let old = try #require(operation.task)
        await prompts.waitForCount(1)
        prompts.replies[0](true)
        await pause.waitForArrival()
        #expect(phases.last == .waitingForDownload(source))
        operation.cancel()
        await pause.release()
        await old.value
        #expect(reads.state.withLock { $0.reads.isEmpty })
        #expect(completions == 0)
    }

    @Test func earlierReplyCannotApproveALaterPromptInTheSameOperation() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        let operation = ChecksumOperation(calculate: { urls, _, consent, _ in
            guard try await consent([urls[0]]) else { throw ChecksumReadError.downloadDeclined }
            guard try await consent([urls[1]]) else { throw ChecksumReadError.downloadDeclined }
            try Task.checkCancellation()
            reads.state.withLock { $0.reads.append(contentsOf: urls) }
            return ["source", "comparison"]
        }, presentConsent: prompts.present)
        var declined = false
        operation.start(urls: [source, comparison], algorithm: "SHA256", window: nil, update: { _ in }, completion: { result in
            if case .failure(let error) = result { declined = error as? ChecksumReadError == .downloadDeclined }
        })
        let task = try #require(operation.task)
        await prompts.waitForCount(1)
        prompts.replies[0](true)
        await prompts.waitForCount(2)
        #expect(prompts.urls == [[source], [comparison]])
        prompts.replies[0](true)
        #expect(reads.state.withLock { $0.reads.isEmpty })
        prompts.replies[1](false)
        await task.value
        #expect(declined)
        #expect(reads.state.withLock { $0.reads.isEmpty })
    }

    @Test func releasingOperationDismissesPendingConsent() async throws {
        let reads = ChecksumReads(), prompts = ChecksumPrompts()
        var operation: ChecksumOperation? = ChecksumOperation(calculate: reads.calculate, presentConsent: prompts.present)
        weak var released = operation
        operation?.start(urls: [source], algorithm: "SHA256", window: nil, update: { _ in }, completion: { _ in Issue.record("Released operation published a result") })
        let old = try #require(operation?.task)
        await prompts.waitForCount(1)
        operation = nil
        #expect(released == nil)
        #expect(prompts.dismissals == 1)
        prompts.replies[0](true)
        await old.value
        #expect(reads.state.withLock { $0.reads.isEmpty })
    }
}
