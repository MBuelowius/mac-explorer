import Foundation
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private enum CommitReadError: Error { case deadline }

@MainActor
final class CommitReadGate {
    @MainActor
    final class Call {
        let folder: URL
        let urls: [URL]
        let policy: GitItemHistoryCachePolicy
        private var completion: CheckedContinuation<GitItemHistory?, any Error>?
        init(folder: URL, urls: [URL], policy: GitItemHistoryCachePolicy, completion: CheckedContinuation<GitItemHistory?, any Error>) {
            self.folder = folder; self.urls = urls; self.policy = policy; self.completion = completion
        }
        func finish(_ result: GitItemHistory?) {
            let pending = completion; completion = nil; pending?.resume(returning: result)
        }
        func fail(_ error: any Error) {
            let pending = completion; completion = nil; pending?.resume(throwing: error)
        }
    }
    private(set) var calls: [Call] = []
    private var queued: [Call] = []
    private var waiter: (continuation: CheckedContinuation<Call, any Error>, deadline: DispatchWorkItem)?
    var reader: GitCommitDetails.Reader {
        { [self] folder, urls, policy in try await read(folder, urls, policy) }
    }
    private func read(_ folder: URL, _ urls: [URL], _ policy: GitItemHistoryCachePolicy) async throws -> GitItemHistory? {
        try await withCheckedThrowingContinuation { completion in
            let call = Call(folder: folder, urls: urls, policy: policy, completion: completion)
            calls.append(call)
            if let waiter { self.waiter = nil; waiter.deadline.cancel(); waiter.continuation.resume(returning: call) }
            else { queued.append(call) }
        }
    }
    func cancelAll() {
        for call in calls { call.fail(CancellationError()) }
        if let waiter {
            self.waiter = nil
            waiter.deadline.cancel()
            waiter.continuation.resume(throwing: CancellationError())
        }
    }
    func next() async throws -> Call {
        if !queued.isEmpty { return queued.removeFirst() }
        return try await withCheckedThrowingContinuation { continuation in
            let deadline = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let pending = self.waiter else { return }
                    self.waiter = nil
                    pending.continuation.resume(throwing: CommitReadError.deadline)
                }
            }
            waiter = (continuation, deadline)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: deadline)
        }
    }
}

@MainActor
func authorHistory(_ urls: [URL], names: [String]? = nil) -> GitItemHistory {
    GitItemHistory(root: urls[0].deletingLastPathComponent(), capturedHEAD: String(repeating: "a", count: 40),
                   examinedCommitCount: 2, items: urls.enumerated().map { index, url in
        let outcome: GitItemHistoryOutcome = names.map {
            .commit(GitItemCommit(fullSHA: String(repeating: "b", count: 40), authorName: $0[index], authorDate: .distantPast, subject: "Fixture"))
        } ?? .noCommit
        return GitItemHistoryEntry(url: url, outcome: outcome)
    })
}

@MainActor
private final class CommitDebounceGate {
    private var entered = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var completion: CheckedContinuation<Void, Never>?
    func pause() async {
        entered = true
        arrival?.resume(); arrival = nil
        await withCheckedContinuation { completion = $0 }
    }
    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { arrival = $0 }
    }
    func release() { completion?.resume(); completion = nil }
}

extension AppKitWindowTests {
@Suite @MainActor
struct GitCommitDetailsTests {
    let folder = URL(fileURLWithPath: "/author-fixture", isDirectory: true)
    func owner(_ gate: CommitReadGate) -> GitCommitDetails {
        GitCommitDetails(reader: gate.reader, debounce: {})
    }

    @Test func independentOwnersCapDirectViewportAndPreserveByteDistinctNames() async throws {
        let firstGate = CommitReadGate(), secondGate = CommitReadGate()
        let first = owner(firstGate), second = owner(secondGate)
        let urls = [folder.appendingPathComponent("\u{2126}"), folder.appendingPathComponent("\u{03a9}")]
            + (0..<80).map { folder.appendingPathComponent("file\($0)") }
        for item in [first, second] { item.accept(folder: folder, search: false, generation: UUID()) }
        first.update(visibleURLs: Array(urls.prefix(2)) + urls + [folder.appendingPathComponent("nested/offscreen")], eligible: true)
        second.update(visibleURLs: [urls[2]], eligible: true)
        let a = try await firstGate.next(), b = try await secondGate.next()
        let at = first.task, bt = second.task
        #expect(a.urls.count == 64)
        #expect(a.urls.map(GitCommitDetails.key) == urls.prefix(64).map(GitCommitDetails.key))
        #expect(b.urls == [urls[2]])
        a.finish(authorHistory(a.urls, names: a.urls.indices.map { "Author\($0)" }))
        b.finish(authorHistory(b.urls, names: ["Other pane"]))
        await at?.value; await bt?.value
        #expect(first.cell(for: urls[0]).text == "Author0")
        #expect(first.cell(for: urls[1]).text == "Author1")
        #expect(first.cells.count == 64)
        #expect(first.cell(for: urls[70]).tooltip.contains("Not inspected"))
        #expect(second.cell(for: urls[2]).text == "Other pane")
        first.stop(); second.stop()
    }

    @Test(arguments: [false, true])
    func errorAndNonrepositoryLayoutAreNoOpsUntilNewGeneration(_ nonrepository: Bool) async throws {
        let gate = CommitReadGate()
        let subject = owner(gate), urls = [folder.appendingPathComponent("file")]
        let generation = UUID()
        subject.accept(folder: folder, search: false, generation: generation)
        subject.update(visibleURLs: urls, eligible: true)
        let call = try await gate.next(), task = subject.task
        if nonrepository { call.finish(nil) } else { call.fail(GitItemHistoryError.unavailableHistory) }
        await task?.value
        for _ in 0..<4 {
            subject.accept(folder: folder, search: false, generation: generation)
            subject.update(visibleURLs: urls, eligible: true)
        }
        #expect(gate.calls.count == 1)
        #expect(subject.task == nil)
        #expect(subject.columnAvailable == !nonrepository)
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: urls, eligible: true)
        let refresh = try await gate.next(), refreshTask = subject.task
        if case .reload = refresh.policy {} else { Issue.record("Refresh must reload") }
        refresh.finish(authorHistory(urls))
        await refreshTask?.value
        subject.stop()
    }

    @Test func partialListingKeepsFreshnessAndViewportHasExactSetNoOp() async throws {
        let gate = CommitReadGate(), subject = owner(gate), generation = UUID()
        let urls = (0..<3).map { folder.appendingPathComponent("file\($0)") }
        subject.accept(folder: folder, search: false, generation: generation)
        subject.update(visibleURLs: [urls[0]], eligible: true)
        let first = try await gate.next(), firstTask = subject.task
        if case .reload = first.policy {} else { Issue.record("First batch must reload") }
        first.finish(authorHistory(first.urls)); await firstTask?.value
        subject.accept(folder: folder, search: false, generation: generation)
        subject.update(visibleURLs: [urls[1], urls[2]], eligible: true)
        let second = try await gate.next(), secondTask = subject.task
        if case .reuseSnapshot = second.policy {} else { Issue.record("Partial/scroll must reuse") }
        second.finish(authorHistory(second.urls)); await secondTask?.value
        subject.update(visibleURLs: [urls[2], urls[1]], eligible: true)
        #expect(gate.calls.count == 2)
        #expect(subject.task == nil)
        #expect(subject.cells.count == 2)
        subject.stop()
    }

    @Test(arguments: ["scroll", "acceptedB", "hide", "stop", "search"])
    func lateReadCannotReplaceNewPresentation(_ transition: String) async throws {
        let gate = CommitReadGate(), subject = owner(gate)
        let a = folder.appendingPathComponent("a"), b = folder.appendingPathComponent("b")
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: [a], eligible: true)
        let old = try await gate.next(), oldTask = subject.task
        switch transition {
        case "scroll": subject.update(visibleURLs: [b], eligible: true)
        case "acceptedB":
            subject.accept(folder: folder, search: false, generation: UUID())
            subject.update(visibleURLs: [b], eligible: true)
        case "hide": subject.update(visibleURLs: [a], eligible: false)
        case "search":
            subject.accept(folder: folder, search: true, generation: UUID())
            subject.update(visibleURLs: [b], eligible: true)
        default: subject.stop()
        }
        old.finish(authorHistory([a], names: ["Stale"]))
        await oldTask?.value
        #expect(subject.cell(for: a).text.isEmpty)
        if transition == "scroll" || transition == "acceptedB" {
            let current = try await gate.next(), currentTask = subject.task
            current.finish(authorHistory([b], names: ["Current"]))
            await currentTask?.value
            #expect(subject.cell(for: b).text == "Current")
        }
        subject.stop()
    }

    @Test func navigationFailureRetainsAcceptedSnapshotBeforeAndAfterPartial() async throws {
        let gate = CommitReadGate(), subject = owner(gate)
        let a = folder.appendingPathComponent("a"), b = folder.appendingPathComponent("b")
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: [a], eligible: true)
        let first = try await gate.next(), firstTask = subject.task
        first.finish(authorHistory([a], names: ["A"])); await firstTask?.value
        subject.beginNavigation()
        subject.update(visibleURLs: [b], eligible: true)
        #expect(gate.calls.count == 1)
        subject.resumeAccepted()
        subject.update(visibleURLs: [a], eligible: true)
        #expect(subject.cell(for: a).text == "A")
        #expect(gate.calls.count == 1)
        subject.beginNavigation()
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: [b], eligible: true)
        let partial = try await gate.next(), partialTask = subject.task
        partial.finish(authorHistory([b], names: ["B"])); await partialTask?.value
        subject.resumeAccepted()
        subject.update(visibleURLs: [b], eligible: true)
        #expect(subject.cell(for: b).text == "B")
        #expect(subject.cell(for: a).text.isEmpty)
        #expect(gate.calls.count == 2)
        subject.stop()
    }

    @Test func cancellationAfterQueuedDebounceDoesNotCallReaderOrRetainOwner() async {
        let gate = CommitReadGate()
        let debounce = CommitDebounceGate()
        var subject: GitCommitDetails? = GitCommitDetails(reader: gate.reader, debounce: { await debounce.pause() })
        weak var weakOwner = subject
        subject?.accept(folder: folder, search: false, generation: UUID())
        subject?.update(visibleURLs: [folder.appendingPathComponent("a")], eligible: true)
        let pending = subject?.task
        await debounce.waitUntilEntered()
        subject?.stop()
        subject = nil
        #expect(weakOwner == nil)
        debounce.release()
        await pending?.value
        #expect(gate.calls.isEmpty)
    }
}
}

extension AppKitWindowTests.GitCommitDetailsTests {
    @Test func blankOutcomesEstablishRepositoryAndExplainBoundedCoverage() async throws {
        let gate = CommitReadGate(), subject = owner(gate)
        let urls = [folder.appendingPathComponent("untracked"), folder.appendingPathComponent("older")]
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: urls, eligible: true)
        let read = try await gate.next(), pending = subject.task
        #expect(subject.cell(for: urls[0]).tooltip == "Loading last commit author")
        read.finish(GitItemHistory(root: folder, capturedHEAD: nil, examinedCommitCount: 128,
            items: [.init(url: urls[0], outcome: .noCommit), .init(url: urls[1], outcome: .historyLimit)]))
        await pending?.value
        #expect(subject.repositoryAvailable == true)
        #expect(subject.strings.isEmpty)
        #expect(subject.cell(for: urls[0]).tooltip == "No commit found")
        #expect(subject.cell(for: urls[1]).tooltip.contains("128 commits"))
        subject.stop()
    }
}

@MainActor
func commitHistory(_ urls: [URL], commit: GitItemCommit) -> GitItemHistory {
    GitItemHistory(root: urls[0].deletingLastPathComponent(), capturedHEAD: commit.fullSHA,
                   examinedCommitCount: 2, items: urls.map { .init(url: $0, outcome: .commit(commit)) })
}

extension AppKitWindowTests.GitCommitDetailsTests {
    @Test func oneBatchCachesAllFieldsAndReformatsAuthorDateWithoutReading() async throws {
        let gate = CommitReadGate(), subject = owner(gate)
        let url = folder.appendingPathComponent("unicode")
        let commit = GitItemCommit(fullSHA: "1234567890abcdef1234567890abcdef12345678",
            authorName: "Zoë 作者", authorDate: Date(timeIntervalSince1970: 1_500_000_000), subject: "Fix café — 修正")
        let locale = Locale(identifier: "en_US_POSIX"), zone = TimeZone(secondsFromGMT: 0)!
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let snapshot = renderer.snapshot(format: .universal, now: commit.authorDate)
        subject.refreshPresentation(dateSnapshot: snapshot)
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: [url, url], eligible: true)
        let call = try await gate.next(), pending = subject.task
        #expect(call.urls == [url])
        call.finish(commitHistory([url], commit: commit)); await pending?.value
        #expect(subject.cell(for: url, column: .gitDateDetails).text == "2017-07-14 02:40:00")
        #expect(subject.cell(for: url, column: .gitMessageDetails).text == commit.subject)
        #expect(subject.cell(for: url, column: .gitMessageDetails).tooltip == commit.subject)
        #expect(!subject.cell(for: url, column: .gitMessageDetails).text.contains("\n"))
        #expect(subject.cell(for: url).text == commit.authorName)
        #expect(subject.cell(for: url, column: .gitSHADetails).text == "1234567")
        #expect(subject.cell(for: url, column: .gitSHADetails).tooltip == commit.fullSHA)
        #expect(subject.cells[GitCommitDetails.key(url)]?.count == 4)
        #expect(subject.strings[GitCommitDetails.key(url)]?.count == 4)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        subject.refreshPresentation(dateSnapshot: renderer.snapshot(format: .system, now: commit.authorDate))
        #expect(subject.cell(for: url, column: .gitDateDetails).text == formatter.string(from: commit.authorDate))
        subject.update(visibleURLs: [url], eligible: false)
        subject.update(visibleURLs: [url], eligible: true)
        #expect(gate.calls.count == 1)
        await subject.shutdown()
    }

    @Test(arguments: ["nil", "unborn", "limit", "error", "missing"])
    func everyFieldHasBlankTruthfulStates(_ state: String) async throws {
        let gate = CommitReadGate(), subject = owner(gate)
        let url = folder.appendingPathComponent("file")
        subject.accept(folder: folder, search: false, generation: UUID())
        for column in DetailsColumn.commitColumns {
            #expect(subject.cell(for: url, column: column).text.isEmpty)
            #expect(subject.cell(for: url, column: column).tooltip.contains("Not inspected"))
        }
        subject.update(visibleURLs: [url], eligible: true)
        let call = try await gate.next(), pending = subject.task
        for column in DetailsColumn.commitColumns {
            #expect(subject.cell(for: url, column: column).text.isEmpty)
            #expect(subject.cell(for: url, column: column).tooltip.contains("Loading"))
        }
        switch state {
        case "nil": call.finish(nil)
        case "error": call.fail(GitItemHistoryError.unavailableHistory)
        default:
            call.finish(GitItemHistory(root: folder, capturedHEAD: nil, examinedCommitCount: state == "limit" ? 128 : 0,
                items: state == "missing" ? [] : [.init(url: url, outcome: state == "limit" ? .historyLimit : .noCommit)]))
        }
        await pending?.value
        let explanation = ["nil": "Not a Git repository", "error": "unavailable", "limit": "128 commits",
                           "unborn": "No commit found", "missing": "Not inspected"][state]!
        for column in DetailsColumn.commitColumns {
            #expect(subject.cell(for: url, column: column).text.isEmpty)
            #expect(subject.cell(for: url, column: column).tooltip.contains(explanation))
        }
        subject.update(visibleURLs: [url], eligible: true)
        #expect(gate.calls.count == 1)
        #expect(subject.strings.isEmpty)
        await subject.shutdown()
    }

    @Test func shutdownDrainsCurrentAndSupersededReadersWithoutLatePresentation() async throws {
        let gate = CommitReadGate(), subject = owner(gate)
        let a = folder.appendingPathComponent("a"), b = folder.appendingPathComponent("b")
        subject.accept(folder: folder, search: false, generation: UUID())
        subject.update(visibleURLs: [a], eligible: true)
        let first = try await gate.next()
        subject.update(visibleURLs: [b], eligible: true)
        let second = try await gate.next()
        var drained = false
        subject.stop()
        let shutdown = Task { await subject.shutdown(); drained = true }
        await Task.yield()
        #expect(!drained)
        second.finish(authorHistory([b], names: ["Late B"]))
        await Task.yield()
        #expect(!drained)
        first.finish(authorHistory([a], names: ["Late A"]))
        await shutdown.value
        #expect(drained)
        for column in DetailsColumn.commitColumns {
            #expect(subject.cell(for: a, column: column).text.isEmpty)
            #expect(subject.cell(for: b, column: column).text.isEmpty)
        }
    }
}
