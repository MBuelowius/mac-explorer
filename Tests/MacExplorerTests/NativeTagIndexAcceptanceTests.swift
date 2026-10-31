import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

private struct NativeTagIndexUnavailable: Error, CustomStringConvertible {
    let reason: String
    var description: String { "native tag index unavailable: \(reason)" }
}

private final class NativeTagIndexCancellation: Sendable {
    let flag = Mutex(false)
}

private enum NativeTagIndexLargeLimits {
    static let positiveFileCount = 5_002
    static let inspectionCap = 5_000
    static let setupSeconds = 180
    static let readinessSeconds = 90
    static let providerSeconds = 120
}

@MainActor
private final class NativeTagIndexReadiness {
    private let source = SpotlightTagCandidates()
    private let cancelled = NativeTagIndexCancellation()
    private var continuation: CheckedContinuation<Void, any Error>?
    private var deadline: Task<Void, Never>?
    private var active = false
    private var snapshotting = false
    private var starting = false
    private var deferredEvent = false
    private var expected: Set<String> = []
    private var began = ContinuousClock.now
    private(set) var snapshots = 0
    private(set) var snapshotDuration = Duration.zero
    private(set) var elapsed = Duration.zero
    private(set) var observedCount = 0

    func wait(in root: URL, for urls: [URL], timeoutSeconds: Int = 45) async throws {
        let cancelled = cancelled
        expected = Set(urls.map(\.path))
        began = ContinuousClock.now
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                active = true
                deadline = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(timeoutSeconds)) }
                    catch { return }
                    guard let self else { return }
                    finish(.failure(NativeTagIndexUnavailable(reason: "\(timeoutSeconds)s readiness deadline; observedURLs=\(observedCount), requiredControls=\(expected.count), snapshots=\(snapshots), elapsed=\(began.duration(to: ContinuousClock.now)), aggregateSnapshotTime=\(snapshotDuration); not all controls indexed")))
                }
                starting = true
                let accepted = source.start(in: [root]) { [weak self] _ in self?.observe() }
                starting = false
                if !accepted {
                    finish(.failure(NativeTagIndexUnavailable(reason: "readiness query rejected start")))
                } else if deferredEvent {
                    deferredEvent = false
                    observe()
                }
            }
        } onCancel: {
            cancelled.flag.withLock { $0 = true }
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func observe() {
        guard active else { return }
        guard !cancelled.flag.withLock({ $0 }) else { finish(.failure(CancellationError())); return }
        guard !starting, !snapshotting else { deferredEvent = true; return }
        snapshotting = true
        let cancelled = cancelled
        let start = ContinuousClock.now
        let values = source.snapshot(maximumEntries: nil, isCancelled: { cancelled.flag.withLock { $0 } }).entries
        snapshotDuration += start.duration(to: ContinuousClock.now)
        snapshots += 1
        // The production adapter disables/restores updates and reads only public URL/path attributes.
        let paths = Set(values.compactMap { $0?.standardizedFileURL.path })
        observedCount = paths.count
        snapshotting = false
        if expected.isSubset(of: paths) {
            finish(.success(()))
        } else if deferredEvent {
            deferredEvent = false
            Task { @MainActor [weak self] in self?.observe() }
        }
    }

    private func finish(_ result: Result<Void, any Error>) {
        guard active else { return }
        active = false
        deadline?.cancel()
        deadline = nil
        source.stop()
        elapsed = began.duration(to: ContinuousClock.now)
        let pending = continuation
        continuation = nil
        if cancelled.flag.withLock({ $0 }) { pending?.resume(throwing: CancellationError()) }
        else { pending?.resume(with: result) }
    }
}

@MainActor
private final class NativeTagIndexRun {
    let owner: TagMetadataQuery
    private var task: Task<TagMetadataQuery.Result, any Error>?
    private var drains: [Task<Void, Never>] = []
    private var expired = false

    init(owner: TagMetadataQuery = TagMetadataQuery()) { self.owner = owner }

    func cancel() {
        if let work = owner.pendingMetadataWork { drains.append(work) }
        owner.cancel()
        task?.cancel()
    }

    func perform(tag: String, roots: [URL], cap: Int, timeoutSeconds: Int = 15) async throws -> TagMetadataQuery.Result {
        let resultTask = try owner.start(namedTag: tag, in: roots, maximumCandidateReads: cap)
        task = resultTask
        let deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(timeoutSeconds)) }
            catch { return }
            self?.expired = true
            self?.cancel()
        }
        defer { deadline.cancel() }
        do {
            let result = try await withTaskCancellationHandler {
                try await resultTask.value
            } onCancel: {
                Task { @MainActor in self.cancel() }
            }
            cancel()
            for work in drains { await work.value }
            return result
        } catch {
            cancel()
            for work in drains { await work.value }
            if expired { throw NativeTagIndexUnavailable(reason: "\(timeoutSeconds)s provider deadline (OS metadata drain may take longer)") }
            if error as? TagMetadataQuery.Failure == .startFailed {
                throw NativeTagIndexUnavailable(reason: "provider query rejected start")
            }
            throw error
        }
    }
}

// Unlike the existing spy, this subclass executes the real Foundation start/stop implementations.
// Cancelling immediately after accepted start avoids racing a sleep against a fast completion.
private final class NativeTagIndexCancelQuery: NSMetadataQuery, @unchecked Sendable {
    private struct State: Sendable {
        var accepted = false
        var stops = 0
        var afterStart: (@MainActor @Sendable () -> Void)?
    }
    private let state = Mutex(State())
    var accepted: Bool { state.withLock { $0.accepted } }
    var stops: Int { state.withLock { $0.stops } }
    @MainActor var afterStart: (@MainActor @Sendable () -> Void)? {
        get { state.withLock { $0.afterStart } }
        set { state.withLock { $0.afterStart = newValue } }
    }

    override func start() -> Bool {
        let result = super.start()
        let callback = state.withLock { state in
            state.accepted = result
            return result ? state.afterStart : nil
        }
        if let callback { MainActor.assumeIsolated { callback() } }
        return result
    }

    override func stop() {
        state.withLock { $0.stops += 1 }
        super.stop()
    }
}

@MainActor
private final class NativeTagIndexFixture {
    let engine = TagMutationEngine()
    let parent: URL
    let selected: URL
    let nested: URL
    let tag: String
    private var created = false
    private var identity: FileTags.Identity?
    private var scope: TagMutationScope?
    private(set) var positives: [URL] = []
    private(set) var controls: [URL] = []
    private(set) var outside: URL?
    private(set) var untaggedUnavailable = false

    init() {
        let id = UUID().uuidString
        parent = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("NativeTagIndexAcceptance-\(id)", isDirectory: true).standardizedFileURL
        selected = parent.appendingPathComponent("Selected", isDirectory: true)
        nested = selected.appendingPathComponent("01-Nested", isDirectory: true)
        tag = "Native Tag \(id)"
    }

    func prepare(large: Bool = false) async throws {
        let began = ContinuousClock.now
        func checkPreparation() throws {
            try Task.checkCancellation()
            if large && began.duration(to: ContinuousClock.now) >= .seconds(NativeTagIndexLargeLimits.setupSeconds) {
                throw NativeTagIndexUnavailable(reason: "\(NativeTagIndexLargeLimits.setupSeconds)s cooperative setup deadline (OS calls may take longer)")
            }
        }
        try checkPreparation()
        let home = parent.deletingLastPathComponent()
        // Admission reads known paths only; it neither enumerates nor queries Home.
        // Keep the engine's default recognized cloud roots and native physical/locality policy.
        // Admission and fixture writes are separate path operations, not atomic authorization.
        _ = try await engine.captureScope(roots: [home], excludedRoots: [])
        let homeAnchor = try await TagMetadataReadPolicy.native.validateRoot(home)
        guard homeAnchor.logicalURL.path == homeAnchor.physicalURL.path else {
            throw NativeTagIndexUnavailable(reason: "Home spelling is not its physical anchor")
        }
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
        created = true
        print("NativeTagIndex acceptance owned fixture=\(parent.path); cleanup only this UUID parent")
        let admitted = try await engine.captureScope(roots: [parent], excludedRoots: [])
        scope = admitted
        identity = try await engine.snapshot(parent, in: admitted).identity
        for directory in [selected, nested] {
            try checkPreparation()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            _ = try await engine.captureScope(roots: [directory], excludedRoots: [])
            try await setTag(tag, on: directory, in: admitted)
        }
        let positiveFileCount = large ? NativeTagIndexLargeLimits.positiveFileCount : 11
        for index in 0..<positiveFileCount {
            try checkPreparation()
            let directory = large ? nested : (index < 6 ? selected : nested)
            let file = directory.appendingPathComponent(String(format: "00-exact-%02d.txt", index))
            try Data("owned ASCII fixture\n".utf8).write(to: file, options: .withoutOverwriting)
            try await setTag(tag, on: file, in: admitted)
            positives.append(file)
        }
        // Internal whitespace is preserved by the descriptor encoder; it trims edge whitespace.
        let names: [String?] = [tag + "-near", tag.lowercased(), tag.replacingOccurrences(of: "Native Tag", with: "Native  Tag"), nil]
        for (index, name) in names.enumerated() {
            try checkPreparation()
            let file = selected.appendingPathComponent("control-\(index).txt")
            try Data("owned control\n".utf8).write(to: file, options: .withoutOverwriting)
            if let name { try await setTag(name, on: file, in: admitted) }
            controls.append(file)
        }
        try checkPreparation()
        let sibling = parent.appendingPathComponent("outside.txt")
        try Data("owned outside control\n".utf8).write(to: sibling, options: .withoutOverwriting)
        try await setTag(tag, on: sibling, in: admitted)
        outside = sibling
        let untagged = try #require(controls.last)
        let candidate = try await TagMetadataReadPolicy.native.candidate(untagged,
            in: [try await TagMetadataReadPolicy.native.validateRoot(selected)], isCancelled: { false })
        switch candidate {
        case .tags(let names): try #require(names.isEmpty)
        case .excluded(.unavailableMetadata): untaggedUnavailable = true
        case .excluded(let reason): throw NativeTagIndexUnavailable(reason: "untagged control excluded: \(reason)")
        }
        try checkPreparation()
    }

    private func setTag(_ name: String, on url: URL, in scope: TagMutationScope) async throws {
        let snapshot = try await engine.snapshot(url, in: scope)
        let result = await engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag(name)]), in: scope)
        try #require(result.outcome == .changed && result.receipt?.verified == true,
                     "Native descriptor tag write must return a verified receipt")
        let names = try await TagMetadataReadPolicy.native.tagNames(url)
        guard names == [name] else {
            throw NativeTagIndexUnavailable(reason: "public Finder tag names did not preserve fixture name at \(url.path)")
        }
    }

    func cleanup() async throws {
        // Identity verification must still run when the acceptance task was cancelled.
        try await Task { @MainActor [self] in
            guard created else { return }
            guard let scope, let identity else {
                throw NativeTagIndexUnavailable(reason: "fixture ownership identity unavailable; retain for manager cleanup: \(parent.path)")
            }
            let current = try await engine.snapshot(parent, in: scope)
            guard current.identity == identity else {
                throw NativeTagIndexUnavailable(reason: "fixture identity changed; retain: \(parent.path)")
            }
            try FileManager.default.removeItem(at: parent)
            created = false
        }.value
    }
}

extension AppKitWindowTests {
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MAC_EXPLORER_RUN_NATIVE_TAG_INDEX_ACCEPTANCE"] == "1"))
@MainActor
struct NativeTagIndexAcceptanceTests {
    @Test func genuineScopedIndexMatchingBudgetAndCancellation() async throws {
        let fixture = NativeTagIndexFixture()
        do {
            do { try await fixture.prepare() }
            catch { throw NativeTagIndexUnavailable(reason: "safe fixture admission/setup failed: \(error)") }
            let outside = try #require(fixture.outside)
            let readiness = NativeTagIndexReadiness()
            try await readiness.wait(in: fixture.parent,
                for: fixture.positives + fixture.controls + [outside, fixture.selected, fixture.nested])
            print("NativeTagIndex readiness root=\(fixture.parent.path) files=16 snapshots=\(readiness.snapshots) indexedURLs=\(readiness.observedCount) elapsed=\(readiness.elapsed) snapshotTime=\(readiness.snapshotDuration)")

            let roots = [fixture.selected, fixture.nested, fixture.selected]
            let began = ContinuousClock.now
            let result = try await NativeTagIndexRun().perform(tag: fixture.tag, roots: roots, cap: 64)
            let paths = result.urls.map(\.path)
            let positivePaths = Set(fixture.positives.map(\.path))
            let permitted = positivePaths.union([fixture.selected.path, fixture.nested.path])
            #expect(positivePaths.isSubset(of: Set(paths)))
            #expect(Set(paths).isSubset(of: permitted))
            #expect(paths.count == Set(paths).count)
            #expect(result.urls == result.urls.sorted { $0.absoluteString < $1.absoluteString })
            #expect(!paths.contains(outside.path))
            #expect(fixture.controls.allSatisfy { !paths.contains($0.path) })
            #expect(result.completion == .finishedGathering)
            #expect(result.candidateMetadataReadCount >= 15)
            #expect(result.unreadSnapshotCandidateCount == 0)
            let exclusions: [TagMetadataQuery.Exclusion: Int] = fixture.untaggedUnavailable ? [.unavailableMetadata: 1] : [:]
            #expect(result.exclusions == exclusions)
            #expect(result.coverage == (exclusions.isEmpty ? .indexedCandidates : .partialIndexedCandidates))
            print("NativeTagIndex provider cap=64 results=\(paths.count) snapshotCandidates=\(result.snapshotResultCount) inspected=\(result.candidateMetadataReadCount) duplicates=\(result.duplicateURLCount) coverage=\(result.coverage) exclusions=\(result.exclusions) elapsed=\(began.duration(to: ContinuousClock.now))")

            let capBegan = ContinuousClock.now
            let capped = try await NativeTagIndexRun().perform(tag: fixture.tag, roots: [fixture.nested], cap: 1)
            #expect(capped.candidateMetadataReadCount == 1)
            #expect(capped.urls.count == 1)
            #expect(capped.completion == .candidateLimitReached)
            #expect(capped.coverage == .partialIndexedCandidates)
            #expect(capped.snapshotResultCount >= 1)
            #expect(capped.urls.allSatisfy { permitted.contains($0.path) })
            #expect(capped.exclusions.isEmpty)
            print("NativeTagIndex provider cap=1 results=\(capped.urls.count) snapshotCandidates=\(capped.snapshotResultCount) inspected=\(capped.candidateMetadataReadCount) unread=\(capped.unreadSnapshotCandidateCount) elapsed=\(capBegan.duration(to: ContinuousClock.now))")

            let native = NativeTagIndexCancelQuery()
            let cancelBegan = ContinuousClock.now
            let cancellation = NativeTagIndexRun(owner: TagMetadataQuery(source: SpotlightTagCandidates(query: native), policy: .native))
            native.afterStart = { [weak cancellation] in cancellation?.cancel() }
            do {
                _ = try await cancellation.perform(tag: fixture.tag, roots: roots, cap: 64)
                Issue.record("Real native provider delivered results after start cancellation")
            } catch is CancellationError {
                #expect(native.accepted)
                #expect(native.stops == 1)
            }
            native.afterStart = nil
            print("NativeTagIndex cancellation acceptedStart=\(native.accepted) stops=\(native.stops) elapsedIncludingDrain=\(cancelBegan.duration(to: ContinuousClock.now))")
            print("NativeTagIndex limits: 16 owned files; no 5000+/Home/global performance proof; recognition-limited cloud policy; caps bound inspections only; OS metadata calls/drain are not interruptible; provider snapshot cost is not exposed")
        } catch {
            do { try await fixture.cleanup() }
            catch { Issue.record(error) }
            throw error
        }
        try await fixture.cleanup()
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["MAC_EXPLORER_RUN_LARGE_NATIVE_TAG_INDEX_ACCEPTANCE"] == "1"))
@MainActor
struct LargeNativeTagIndexAcceptanceTests {
    @Test func genuineNestedIndexReachesProductionInspectionBudget() async throws {
        let fixture = NativeTagIndexFixture()
        do {
            let setupBegan = ContinuousClock.now
            do { try await fixture.prepare(large: true) }
            catch is CancellationError { throw CancellationError() }
            catch { throw NativeTagIndexUnavailable(reason: "safe large fixture admission/setup failed: \(error)") }
            let outside = try #require(fixture.outside)
            #expect(fixture.positives.count == NativeTagIndexLargeLimits.positiveFileCount)
            #expect(fixture.positives.count > NativeTagIndexLargeLimits.inspectionCap)
            let allPositivesNested = fixture.positives.allSatisfy {
                $0.deletingLastPathComponent().path == fixture.nested.path
            }
            #expect(allPositivesNested)
            print("LargeNativeTagIndex setup positiveFiles=\(fixture.positives.count) controls=\(fixture.controls.count + 1) directories=2 elapsed=\(setupBegan.duration(to: ContinuousClock.now)) cooperativeDeadlineSeconds=\(NativeTagIndexLargeLimits.setupSeconds)")

            // One event-driven native query must observe every manufactured file/control first.
            let readiness = NativeTagIndexReadiness()
            try await readiness.wait(in: fixture.parent,
                for: fixture.positives + fixture.controls + [outside, fixture.selected, fixture.nested],
                timeoutSeconds: NativeTagIndexLargeLimits.readinessSeconds)
            print("LargeNativeTagIndex readiness snapshots=\(readiness.snapshots) indexedURLs=\(readiness.observedCount) elapsed=\(readiness.elapsed) aggregateSnapshotTime=\(readiness.snapshotDuration)")

            // Keep every possible in-scope candidate positive, including the optional root item.
            let positivePaths = Set(fixture.positives.map(\.path))
            let permitted = positivePaths.union([fixture.nested.path])
            let began = ContinuousClock.now
            let result = try await NativeTagIndexRun().perform(tag: fixture.tag,
                roots: [fixture.nested], cap: NativeTagIndexLargeLimits.inspectionCap,
                timeoutSeconds: NativeTagIndexLargeLimits.providerSeconds)
            let providerElapsed = began.duration(to: ContinuousClock.now)
            let paths = result.urls.map(\.path)
            let uniquePaths = Set(paths)
            let allResultsPermitted = uniquePaths.isSubset(of: permitted)
            let allResultsWithinRoot = result.urls.allSatisfy {
                TagMetadataReadPolicy.contains($0, in: fixture.nested)
            }
            let resultsOrdered = result.urls == result.urls.sorted { $0.absoluteString < $1.absoluteString }
            let controlsAbsent = fixture.controls.allSatisfy { !uniquePaths.contains($0.path) }
                && !uniquePaths.contains(outside.path) && !uniquePaths.contains(fixture.selected.path)
            #expect(result.candidateMetadataReadCount == NativeTagIndexLargeLimits.inspectionCap)
            #expect(paths.count == NativeTagIndexLargeLimits.inspectionCap)
            #expect(uniquePaths.count == paths.count)
            #expect(allResultsPermitted)
            #expect(allResultsWithinRoot)
            #expect(resultsOrdered)
            #expect(controlsAbsent)
            #expect(result.completion == .candidateLimitReached)
            #expect(result.coverage == .partialIndexedCandidates)
            #expect(result.exclusions.isEmpty)
            #expect(result.unreadSnapshotCandidateCount >= 0)
            // Progress can stop at exactly the cap; unread need not include the whole index.
            let uniqueSnapshotCandidates = result.candidateMetadataReadCount + result.unreadSnapshotCandidateCount
            #expect(uniqueSnapshotCandidates >= NativeTagIndexLargeLimits.inspectionCap)
            #expect(uniqueSnapshotCandidates <= permitted.count)
            #expect(result.snapshotResultCount == uniqueSnapshotCandidates + result.duplicateURLCount)
            print("LargeNativeTagIndex provider cap=\(NativeTagIndexLargeLimits.inspectionCap) positiveFiles=\(fixture.positives.count) results=\(paths.count) snapshotCandidates=\(result.snapshotResultCount) uniqueSnapshotCandidates=\(uniqueSnapshotCandidates) inspected=\(result.candidateMetadataReadCount) unread=\(result.unreadSnapshotCandidateCount) duplicates=\(result.duplicateURLCount) completion=\(result.completion) coverage=\(result.coverage) exclusions=\(result.exclusions) wallClockIncludingDrain=\(providerElapsed)")
            print("LargeNativeTagIndex limits: fixed manufactured scope; partial indexed coverage only; gathering/snapshot size is not inspection-capped; provider snapshot cost is not exposed; readiness aggregateSnapshotTime is separate; cooperative deadlines cannot interrupt OS calls/drain; no Home/global/completeness/performance-bound/Windows/input/provider-account proof")
        } catch {
            do { try await fixture.cleanup() }
            catch { Issue.record(error) }
            throw error
        }
        try await fixture.cleanup()
    }
}
}
