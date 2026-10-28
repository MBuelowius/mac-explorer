import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

private actor ChecksumPause {
    private var reached = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var resume: CheckedContinuation<Void, Never>?

    func pause() async {
        reached = true
        arrival?.resume(); arrival = nil
        if !released { await withCheckedContinuation { resume = $0 } }
    }
    func waitUntilPaused() async {
        if !reached { await withCheckedContinuation { arrival = $0 } }
    }
    func release() {
        released = true
        resume?.resume(); resume = nil
    }
}

private final class ChecksumFiles: Sendable {
    struct State: Sendable {
        var placeholders: Set<URL> = []
        var downloads: [URL] = []
        var reads: [URL] = []
        var prompts: [[URL]] = []
        var phases: [FileChecksum.Phase] = []
        var downloadMakesLocal = true
        var failDownload = false
        var downloadError = false
    }
    let state = Mutex(State())

    func availability(_ url: URL) -> ChecksumReadPolicy.Availability {
        state.withLock { $0.placeholders.contains(url) ? .downloadRequired : .local }
    }
    func policy(wait: @escaping @Sendable () async throws -> Void = { throw CocoaError(.fileReadUnknown) }) -> ChecksumReadPolicy {
        ChecksumReadPolicy(availability: { self.availability($0) }, startDownload: { url in
            let fail = self.state.withLock {
                $0.downloads.append(url)
                if $0.downloadMakesLocal && !$0.failDownload { $0.placeholders.remove(url) }
                return $0.failDownload
            }
            if fail { throw CocoaError(.ubiquitousFileUnavailable) }
        }, waitForStatusChange: wait, checkDownloadError: { _ in
            if self.state.withLock({ $0.downloadError }) { throw CocoaError(.ubiquitousFileUnavailable) }
        })
    }
    func read(_ url: URL, algorithm: String) throws -> String {
        try FileChecksum.digest(url, algorithm: algorithm, availability: { self.availability($0) }, openForReading: { url in
            self.state.withLock { $0.reads.append(url) }
            return try FileHandle(forReadingFrom: url)
        })
    }
}

@Test func checksumAvailabilityUsesOnlyExistingICloudSignals() {
    #expect(ChecksumReadPolicy.availability(isUbiquitous: false, status: .notDownloaded) == .local)
    #expect(ChecksumReadPolicy.availability(isUbiquitous: nil, status: nil) == .local)
    #expect(ChecksumReadPolicy.availability(isUbiquitous: true, status: .current) == .local)
    #expect(ChecksumReadPolicy.availability(isUbiquitous: true, status: .notDownloaded) == .downloadRequired)
    #expect(ChecksumReadPolicy.availability(isUbiquitous: true, status: .downloaded) == .downloadRequired)
    #expect(ChecksumReadPolicy.availability(isUbiquitous: true, status: nil) == .downloadRequired)
}

@Test func checksumLocalOperationNeedsNoDownloadConsent() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("local", contents: "abc")
    let files = ChecksumFiles()
    let result = try await FileChecksum.calculate([url], algorithm: "SHA256", policy: files.policy(), requestDownloadConsent: { _ in
        Issue.record("Local file prompted for download consent"); return false
    }, readDigest: { try files.read($0, algorithm: $1) })
    #expect(result == [try FileChecksum.sha256(url)])
    #expect(files.state.withLock { $0.reads } == [url])
    #expect(files.state.withLock { $0.downloads.isEmpty })
}

@Test func checksumDirectReadRejectsPlaceholderBeforeOpening() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("placeholder")
    let files = ChecksumFiles()
    files.state.withLock { $0.placeholders = [url] }
    #expect(throws: ChecksumReadError.downloadConsentRequired(url)) {
        try files.read(url, algorithm: "SHA256")
    }
    #expect(files.state.withLock { $0.reads.isEmpty })
    #expect(files.state.withLock { $0.downloads.isEmpty })
}

@Test(arguments: [0, 1, 2])
func checksumComparisonPreflightsSourceAndComparisonBeforeEitherRead(placeholder: Int) async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source", contents: "abc")
    let comparison = try fixture.file("comparison", contents: "abc")
    let pending = placeholder == 2 ? [source, comparison] : [placeholder == 0 ? source : comparison]
    let files = ChecksumFiles(), consent = ChecksumPause()
    files.state.withLock { $0.placeholders = Set(pending) }
    let task = Task {
        try await FileChecksum.calculate([source, comparison], algorithm: "SHA256", policy: files.policy(), requestDownloadConsent: { urls in
            files.state.withLock { $0.prompts.append(urls) }
            await consent.pause()
            return true
        }, readDigest: { try files.read($0, algorithm: $1) })
    }
    await consent.waitUntilPaused()
    #expect(files.state.withLock { $0.prompts } == [pending])
    #expect(files.state.withLock { $0.reads.isEmpty && $0.downloads.isEmpty })
    await consent.release()
    let values = try await task.value
    #expect(values == [try FileChecksum.sha256(source), try FileChecksum.sha256(comparison)])
    #expect(files.state.withLock { $0.downloads } == pending)
    #expect(files.state.withLock { $0.reads } == [source, comparison])
}

@Test func checksumDeclineDoesNotEvenReadLocalComparisonSource() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source"), comparison = try fixture.file("cloud")
    let files = ChecksumFiles()
    files.state.withLock { $0.placeholders = [comparison] }
    do {
        _ = try await FileChecksum.calculate([source, comparison], algorithm: "MD5", policy: files.policy(), requestDownloadConsent: { _ in false }, readDigest: { try files.read($0, algorithm: $1) })
        Issue.record("Declined download returned checksums")
    } catch {
        #expect(error as? ChecksumReadError == .downloadDeclined)
    }
    #expect(files.state.withLock { $0.reads.isEmpty && $0.downloads.isEmpty })
}

@Test func checksumCancellationInvalidatesAnApprovedButPendingPrompt() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("cloud")
    let files = ChecksumFiles(), consent = ChecksumPause()
    files.state.withLock { $0.placeholders = [url] }
    let task = Task {
        try await FileChecksum.calculate([url], algorithm: "SHA256", policy: files.policy(), requestDownloadConsent: { _ in
            await consent.pause(); return true
        }, readDigest: { try files.read($0, algorithm: $1) })
    }
    await consent.waitUntilPaused()
    task.cancel()
    await consent.release()
    do { _ = try await task.value; Issue.record("Cancelled consent started work") }
    catch { #expect(error is CancellationError) }
    #expect(files.state.withLock { $0.reads.isEmpty && $0.downloads.isEmpty })
}

@Test func checksumCancellationWhileWaitingDoesNotReadAfterDownloadCompletes() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("cloud")
    let files = ChecksumFiles(), waiting = ChecksumPause()
    files.state.withLock { $0.placeholders = [url]; $0.downloadMakesLocal = false }
    let task = Task {
        try await FileChecksum.calculate([url], algorithm: "SHA256", policy: files.policy(wait: { await waiting.pause() }), requestDownloadConsent: { _ in true }, phase: { phase in
            files.state.withLock { $0.phases.append(phase) }
        }, readDigest: { try files.read($0, algorithm: $1) })
    }
    await waiting.waitUntilPaused()
    #expect(files.state.withLock { $0.downloads } == [url])
    #expect(files.state.withLock { $0.phases.last } == .waitingForDownload(url))
    #expect(files.state.withLock { $0.reads.isEmpty })
    task.cancel()
    files.state.withLock { $0.placeholders.remove(url) }
    await waiting.release()
    do { _ = try await task.value; Issue.record("Cancelled download wait read contents") }
    catch { #expect(error is CancellationError) }
    #expect(files.state.withLock { $0.reads.isEmpty })
}

@Test func checksumWaitsForCurrentStatusBeforeReading() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("cloud")
    let files = ChecksumFiles(), waiting = ChecksumPause()
    files.state.withLock { $0.placeholders = [url]; $0.downloadMakesLocal = false }
    let task = Task {
        try await FileChecksum.calculate([url], algorithm: "SHA256", policy: files.policy(wait: { await waiting.pause() }), requestDownloadConsent: { _ in true }, readDigest: { try files.read($0, algorithm: $1) })
    }
    await waiting.waitUntilPaused()
    #expect(files.state.withLock { $0.reads.isEmpty })
    files.state.withLock { $0.placeholders.remove(url) }
    await waiting.release()
    #expect(try await task.value == [try FileChecksum.sha256(url)])
    #expect(files.state.withLock { $0.reads } == [url])
}

@Test(arguments: [false, true])
func checksumDownloadFailureAllowsFreshConsentAndRetry(statusFailure: Bool) async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("cloud")
    let files = ChecksumFiles()
    files.state.withLock {
        $0.placeholders = [url]
        $0.failDownload = !statusFailure
        $0.downloadMakesLocal = !statusFailure
        $0.downloadError = statusFailure
    }
    let policy = files.policy(wait: {})
    do {
        _ = try await FileChecksum.calculate([url], algorithm: "SHA256", policy: policy, requestDownloadConsent: { urls in
            files.state.withLock { $0.prompts.append(urls) }; return true
        }, readDigest: { try files.read($0, algorithm: $1) })
        Issue.record("Download failure returned a checksum")
    } catch { #expect(error is CocoaError) }
    #expect(files.state.withLock { $0.reads.isEmpty })
    files.state.withLock { $0.failDownload = false; $0.downloadError = false; $0.downloadMakesLocal = true }
    let values = try await FileChecksum.calculate([url], algorithm: "SHA256", policy: policy, requestDownloadConsent: { urls in
        files.state.withLock { $0.prompts.append(urls) }; return true
    }, readDigest: { try files.read($0, algorithm: $1) })
    #expect(values == [try FileChecksum.sha256(url)])
    #expect(files.state.withLock { $0.prompts } == [[url], [url]])
    #expect(files.state.withLock { $0.reads } == [url])
}

@Test func checksumRechecksAvailabilityAtTheActualOpenBoundary() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("evicted")
    let files = ChecksumFiles()
    do {
        _ = try await FileChecksum.calculate([url], algorithm: "SHA256", policy: files.policy(), requestDownloadConsent: { _ in
            Issue.record("Initially local file prompted"); return false
        }, phase: { phase in
            if case .calculating = phase { files.state.withLock { $0.placeholders.insert(url) } }
        }, readDigest: { try files.read($0, algorithm: $1) })
        Issue.record("Read a file evicted after preflight")
    } catch { #expect(error as? ChecksumReadError == .downloadConsentRequired(url)) }
    #expect(files.state.withLock { $0.reads.isEmpty && $0.downloads.isEmpty })
}

@Test func checksumCancellationImmediatelyBeforeReadingDoesNotOpen() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let url = try fixture.file("local")
    let files = ChecksumFiles()
    let task = Task {
        try await FileChecksum.calculate([url], algorithm: "SHA256", policy: files.policy(), requestDownloadConsent: { _ in false }, phase: { phase in
            if case .calculating = phase { withUnsafeCurrentTask { $0?.cancel() } }
        }, readDigest: { try files.read($0, algorithm: $1) })
    }
    do { _ = try await task.value; Issue.record("Cancelled checksum returned a value") }
    catch { #expect(error is CancellationError) }
    #expect(files.state.withLock { $0.reads.isEmpty })
}
