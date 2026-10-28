import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

// Every URL and metadata value below is injected. No test starts a real Spotlight query,
// reads a filesystem fixture, opens file contents, or requests a download.
private let tagQueryRoot = URL(fileURLWithPath: "/tag-query-fixture", isDirectory: true)

private actor TagQueryPause {
    private var reached = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pause() async {
        reached = true
        arrival?.resume()
        arrival = nil
        if !released { await withCheckedContinuation { releaseWaiter = $0 } }
    }

    func waitUntilReached() async {
        if !reached { await withCheckedContinuation { arrival = $0 } }
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

@MainActor private final class InjectedTagCandidates: TagMetadataCandidateSource {
    var values: [URL?] = []
    var startSucceeds = true
    var duringSnapshot: (@MainActor () -> Void)?
    private(set) var roots: [URL] = []
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var snapshots = 0
    private(set) var observerCount = 0
    private var receiver: (@MainActor (TagMetadataQueryEvent) -> Void)?
    private var lateReceiver: (@MainActor (TagMetadataQueryEvent) -> Void)?
    private var startWaiter: CheckedContinuation<Void, Never>?

    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool {
        self.roots = roots
        starts += 1
        observerCount = 3
        receiver = receive
        lateReceiver = receive
        startWaiter?.resume()
        startWaiter = nil
        return startSucceeds
    }

    func waitUntilStarted() async {
        if starts == 0 { await withCheckedContinuation { startWaiter = $0 } }
    }

    func snapshot(isCancelled: @Sendable () -> Bool) -> [URL?] {
        snapshots += 1
        let snapshot = values
        let action = duringSnapshot
        duringSnapshot = nil
        action?()
        return isCancelled() ? [] : snapshot
    }

    func emit(_ event: TagMetadataQueryEvent) { receiver?(event) }
    func emitLate(_ event: TagMetadataQueryEvent) { lateReceiver?(event) }

    func stop() {
        stops += 1
        observerCount = 0
        receiver = nil
    }
}

private final class InjectedTagMetadata: Sendable {
    struct State: Sendable {
        var locations: [URL: TagMetadataReadPolicy.Location] = [:]
        var names: [URL: [String]] = [:]
        var missingNames: Set<URL> = []
        var locationFailures: Set<URL> = []
        var tagFailures: Set<URL> = []
        var locationReads: [URL] = []
        var tagReads: [URL] = []
    }

    let state = Mutex(State())

    func policy(locationPause: @escaping @Sendable (URL) async -> Void = { _ in },
                tagPause: @escaping @Sendable (URL) async -> Void = { _ in }) -> TagMetadataReadPolicy {
        TagMetadataReadPolicy(location: { url in
            self.state.withLock { $0.locationReads.append(url) }
            await locationPause(url)
            return try self.state.withLock { state in
                if state.locationFailures.contains(url) { throw CocoaError(.fileReadNoPermission) }
                return state.locations[url] ?? TagMetadataReadPolicy.Location(
                    isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false
                )
            }
        }, tagNames: { url in
            self.state.withLock { $0.tagReads.append(url) }
            await tagPause(url)
            return try self.state.withLock { state in
                if state.tagFailures.contains(url) { throw CocoaError(.fileReadNoPermission) }
                return state.missingNames.contains(url) ? nil : state.names[url] ?? []
            }
        })
    }
}

@Test @MainActor func scopedTagQueryWaitsForGatheringAndMatchesExactNames() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let c = tagQueryRoot.appendingPathComponent("c", isDirectory: false)
    let d = tagQueryRoot.appendingPathComponent("elsewhere/d", isDirectory: false)
    source.values = [d, c, b, a]
    metadata.state.withLock { $0.names = [a: ["Green"], b: ["green"], c: [" Green ", "Green-ish"], d: ["Green"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Green", in: [tagQueryRoot], maximumCandidateReads: 10_000) }
    await source.waitUntilStarted()
    source.emit(.gatheringProgress)
    #expect(source.stops == 0)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(source.roots == [tagQueryRoot])
    #expect(result.urls == [a, d])
    #expect(result.completion == .finishedGathering)
    #expect(result.coverage == .indexedCandidates)
    #expect(result.candidateMetadataReadCount == 4)
    #expect(metadata.state.withLock { $0.tagReads } == [a, b, c, d])
    #expect(source.stops == 1 && source.observerCount == 0)
    source.emitLate(.finishedGathering)
    source.emitLate(.gatheringProgress)
    query.cancel()
    #expect(source.snapshots == 2 && source.stops == 1)
}

@Test @MainActor func scopedTagQueryCapsBeforeNextCandidateMetadataRead() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let c = tagQueryRoot.appendingPathComponent("c", isDirectory: false)
    source.values = [c, a, b]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"], c: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2) }
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [a, b])
    #expect(result.completion == .candidateLimitReached)
    #expect(result.coverage == .partialIndexedCandidates)
    #expect(result.snapshotResultCount == 3 && result.unreadSnapshotCandidateCount == 1)
    #expect(result.candidateMetadataReadCount == 2)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a, b])
    #expect(metadata.state.withLock { $0.tagReads } == [a, b])
    #expect(source.stops == 1 && source.observerCount == 0)
}

@Test(arguments: [false, true]) @MainActor
func scopedTagQueryDistinguishesCapFromFinishedAtExactLimit(finished: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = [tagQueryRoot.appendingPathComponent("a", isDirectory: false)]
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1) }
    await source.waitUntilStarted()
    source.emit(finished ? .finishedGathering : .gatheringProgress)
    let result = try await task.value
    #expect(result.completion == (finished ? .finishedGathering : .candidateLimitReached))
    #expect(result.coverage == (finished ? .indexedCandidates : .partialIndexedCandidates))
    #expect(result.unreadSnapshotCandidateCount == 0)
    source.emitLate(.finishedGathering)
    #expect(source.snapshots == 1 && source.stops == 1)
}

@Test @MainActor func scopedTagQueryRejectsEmptyRootsAndNonpositiveCapsBeforeMetadata() async {
    let invalid: [([URL], Int, TagMetadataQuery.Failure)] = [
        ([], 10_000, .emptyRoots), ([tagQueryRoot], 0, .invalidCandidateLimit),
        ([tagQueryRoot], -1, .invalidCandidateLimit)
    ]
    for (roots, cap, expected) in invalid {
        let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
        let query = TagMetadataQuery(source: source, policy: metadata.policy())
        do {
            _ = try await query.results(namedTag: "Tag", in: roots, maximumCandidateReads: cap)
            Issue.record("Invalid query was accepted")
        } catch { #expect(error as? TagMetadataQuery.Failure == expected) }
        #expect(source.starts == 0 && source.stops == 0)
        #expect(metadata.state.withLock { $0.locationReads.isEmpty && $0.tagReads.isEmpty })
    }
}

@Test @MainActor func scopedTagQueryRejectsNonfileAndRemoteAuthorityRoots() async throws {
    let invalid = try [#require(URL(string: "https://example.com/folder")),
                       #require(URL(string: "file://remote.example/folder"))]
    for root in invalid {
        let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
        let query = TagMetadataQuery(source: source, policy: metadata.policy())
        do {
            _ = try await query.results(namedTag: "Tag", in: [root], maximumCandidateReads: 1)
            Issue.record("Nonlocal root was accepted")
        } catch { #expect(error as? TagMetadataQuery.Failure == .invalidRoot(root)) }
        #expect(source.starts == 0)
        #expect(metadata.state.withLock { $0.locationReads.isEmpty })
    }
}

@Test @MainActor func scopedTagQueryKeepsFinishDeliveredWhileTakingSnapshot() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let url = tagQueryRoot.appendingPathComponent("final-batch", isDirectory: false)
    metadata.state.withLock { $0.names[url] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 10) }
    await source.waitUntilStarted()
    source.duringSnapshot = { [weak source] in
        source?.emit(.gatheringProgress)
        source?.values = [url]
        source?.emit(.finishedGathering)
    }
    source.emit(.gatheringProgress)
    let result = try await task.value
    #expect(result.completion == .finishedGathering && result.urls == [url])
    #expect(source.snapshots == 2 && source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagQueryRejectsInvalidCloudAndUnknownRootMetadata() async {
    typealias Location = TagMetadataReadPolicy.Location
    let invalid: [(Location, TagMetadataQuery.Failure)] = [
        (Location(isDirectory: false, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false), .invalidRoot(tagQueryRoot)),
        (Location(isDirectory: true, isLocalVolume: false, isUbiquitous: false, isSymbolicLink: false), .nonlocalRoot(tagQueryRoot)),
        (Location(isDirectory: true, isLocalVolume: true, isUbiquitous: true, isSymbolicLink: false), .ubiquitousRoot(tagQueryRoot)),
        (Location(isDirectory: true, isLocalVolume: nil, isUbiquitous: false, isSymbolicLink: false), .unavailableRootMetadata(tagQueryRoot)),
        (Location(isDirectory: true, isLocalVolume: true, isUbiquitous: nil, isSymbolicLink: false), .unavailableRootMetadata(tagQueryRoot)),
        (Location(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: true), .invalidRoot(tagQueryRoot))
    ]
    for (location, expected) in invalid {
        let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
        metadata.state.withLock { $0.locations[tagQueryRoot] = location }
        let query = TagMetadataQuery(source: source, policy: metadata.policy())
        do {
            _ = try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
            Issue.record("Unsupported root metadata was accepted")
        } catch { #expect(error as? TagMetadataQuery.Failure == expected) }
        #expect(source.starts == 0 && source.observerCount == 0)
        #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    }
}

@Test @MainActor func scopedTagQueryReportsUnreadableRootBeforeStarting() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    metadata.state.withLock { $0.locationFailures = [tagQueryRoot] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    do {
        _ = try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
        Issue.record("Unreadable root was accepted")
    } catch { #expect(error as? TagMetadataQuery.Failure == .unavailableRootMetadata(tagQueryRoot)) }
    #expect(source.starts == 0 && source.stops == 0)
}

@Test @MainActor func scopedTagQueryDeduplicatesStandardizedURLsAndRoots() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let alias = URL(fileURLWithPath: "/tag-query-fixture/sub/../a", isDirectory: false)
    source.values = [b, alias, a, b]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot, tagQueryRoot], maximumCandidateReads: 2) }
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [a, b])
    #expect(result.duplicateURLCount == 2 && result.candidateMetadataReadCount == 2)
    #expect(result.completion == .finishedGathering)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a, b])
    #expect(source.roots == [tagQueryRoot])
}

@Test(arguments: [false, true]) @MainActor
func scopedTagQueryEmptyMeansNoMatchAmongIndexedCandidates(hasCandidate: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = hasCandidate ? [tagQueryRoot.appendingPathComponent("untagged", isDirectory: false)] : []
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Absent", in: [tagQueryRoot], maximumCandidateReads: 10) }
    await source.waitUntilStarted()
    source.emit(.gatheringProgress)
    #expect(source.stops == 0 && source.observerCount == 3)
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls.isEmpty && result.coverage == .indexedCandidates)
    #expect(result.completion == .finishedGathering)
    #expect(result.candidateMetadataReadCount == (hasCandidate ? 1 : 0))
    #expect(source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagQueryCountsExcludedCandidatesWithoutReadingTheirTags() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let cloud = tagQueryRoot.appendingPathComponent("cloud", isDirectory: false)
    let remote = tagQueryRoot.appendingPathComponent("remote", isDirectory: false)
    let link = tagQueryRoot.appendingPathComponent("link", isDirectory: false)
    let unknown = tagQueryRoot.appendingPathComponent("unknown", isDirectory: false)
    let missing = tagQueryRoot.appendingPathComponent("missing", isDirectory: false)
    let failed = tagQueryRoot.appendingPathComponent("failed", isDirectory: false)
    let outside = URL(fileURLWithPath: "/tag-query-fixture-other/outside", isDirectory: false)
    let nonfile = try #require(URL(string: "https://example.com/item"))
    source.values = [cloud, remote, link, unknown, missing, failed, outside, nonfile, nil]
    metadata.state.withLock {
        $0.locations[cloud] = .init(isDirectory: false, isLocalVolume: true, isUbiquitous: true, isSymbolicLink: false)
        $0.locations[remote] = .init(isDirectory: false, isLocalVolume: false, isUbiquitous: false, isSymbolicLink: false)
        $0.locations[link] = .init(isDirectory: false, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: true)
        $0.locations[unknown] = .init(isDirectory: false, isLocalVolume: true, isUbiquitous: nil, isSymbolicLink: false)
        $0.missingNames = [missing]
        $0.tagFailures = [failed]
    }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 6) }
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls.isEmpty && result.coverage == .partialIndexedCandidates)
    #expect(result.completion == .finishedGathering && result.candidateMetadataReadCount == 6)
    #expect(result.exclusions == [
        .ubiquitousItem: 1, .nonlocalVolume: 1, .symbolicLink: 1, .unavailableMetadata: 2,
        .metadataReadFailed: 1, .outsideRoots: 1, .invalidResultURL: 1, .missingResultURL: 1
    ])
    #expect(metadata.state.withLock { $0.tagReads } == [failed, missing])
    #expect(!metadata.state.withLock { $0.locationReads.contains(outside) })
}

@Test @MainActor func scopedTagQueryCancelledTaskDoesNotStartOrReadMetadata() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1) }
    task.cancel()
    do { _ = try await task.value; Issue.record("Cancelled task returned results") }
    catch { #expect(error is CancellationError) }
    #expect(source.starts == 0 && source.stops == 0)
    #expect(metadata.state.withLock { $0.locationReads.isEmpty && $0.tagReads.isEmpty })
}

@Test @MainActor func scopedTagQueryExplicitCancellationBeforeStartPreventsReads() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    query.cancel()
    do {
        _ = try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
        Issue.record("Cancelled query started")
    } catch { #expect(error is CancellationError) }
    #expect(source.starts == 0 && source.stops == 0)
    #expect(metadata.state.withLock { $0.locationReads.isEmpty })
}

@Test @MainActor func scopedTagQueryCancellationDuringRootReadCompletesBeforeReadReturns() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), pause = TagQueryPause()
    let policy = metadata.policy(locationPause: { _ in await pause.pause() })
    let query = TagMetadataQuery(source: source, policy: policy)
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1) }
    await pause.waitUntilReached()
    task.cancel()
    do { _ = try await task.value; Issue.record("Cancelled validation returned results") }
    catch { #expect(error is CancellationError) }
    #expect(source.starts == 0 && source.observerCount == 0)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    await pause.release()
}

@Test @MainActor func scopedTagQueryCancellationWhileGatheringStopsOnceAndIgnoresLateEvents() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1) }
    await source.waitUntilStarted()
    task.cancel()
    // Simulate a notification already queued before the main-actor cancellation handler ran.
    source.emit(.finishedGathering)
    do { _ = try await task.value; Issue.record("Cancelled gathering returned results") }
    catch { #expect(error is CancellationError) }
    source.emitLate(.gatheringProgress)
    source.emitLate(.finishedGathering)
    query.cancel()
    #expect(source.stops == 1 && source.observerCount == 0 && source.snapshots == 0)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
}

@Test(arguments: [false, true]) @MainActor
func scopedTagQueryCancellationDuringCandidateReadRejectsLateMetadata(pauseTags: Bool) async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), pause = TagQueryPause()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    source.values = [b, a]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"]] }
    let policy = metadata.policy(locationPause: { url in
        if !pauseTags && url == a { await pause.pause() }
    }, tagPause: { _ in
        if pauseTags { await pause.pause() }
    })
    let query = TagMetadataQuery(source: source, policy: policy)
    let task = Task { try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2) }
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    await pause.waitUntilReached()
    source.emitLate(.finishedGathering)
    source.emitLate(.gatheringProgress)
    task.cancel()
    do { _ = try await task.value; Issue.record("Cancelled metadata read returned matches") }
    catch { #expect(error is CancellationError) }
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a])
    #expect(metadata.state.withLock { $0.tagReads } == (pauseTags ? [a] : []))
    source.emitLate(.finishedGathering)
    source.emitLate(.gatheringProgress)
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
    await pause.release()
}

@Test @MainActor func scopedTagQueryStartFailureCleansUpAndCannotRestart() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.startSucceeds = false
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    do {
        _ = try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
        Issue.record("Failed start returned results")
    } catch { #expect(error as? TagMetadataQuery.Failure == .startFailed) }
    source.emitLate(.finishedGathering)
    do {
        _ = try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
        Issue.record("Single-use query restarted")
    } catch { #expect(error as? TagMetadataQuery.Failure == .alreadyUsed) }
    #expect(source.starts == 1 && source.stops == 1 && source.observerCount == 0 && source.snapshots == 0)
}

// The native adapter receives a query whose start/stop/result methods are entirely overridden.
// Notification delivery and snapshot locking are exercised without executing Spotlight.
private final class TagQueryNativeSpy: NSMetadataQuery, @unchecked Sendable {
    struct State: Sendable {
        var urls: [URL] = []
        var startSucceeds = true
        var starts = 0
        var stops = 0
        var updateDepth = 0
        var snapshotLog: [String] = []
    }
    let state = Mutex(State())

    override func start() -> Bool { state.withLock { $0.starts += 1; return $0.startSucceeds } }
    override func stop() { state.withLock { $0.stops += 1 } }
    override var resultCount: Int { state.withLock { $0.urls.count } }
    override func disableUpdates() { state.withLock { $0.updateDepth += 1; $0.snapshotLog.append("disable") } }
    override func enableUpdates() { state.withLock { $0.updateDepth -= 1; $0.snapshotLog.append("enable") } }
    override func result(at index: Int) -> Any {
        let url = state.withLock {
            $0.snapshotLog.append("result:\(index):depth:\($0.updateDepth)")
            return $0.urls[index]
        }
        // An unexpected native result must stay missing, with no path/attribute fallback.
        return url
    }
}

private final class TagQueryNotifications: NotificationCenter, @unchecked Sendable {
    struct Counts: Sendable { var added = 0; var removed = 0 }
    let counts = Mutex(Counts())

    override func addObserver(forName name: Notification.Name?, object: Any?, queue: OperationQueue?,
                              using block: @escaping @Sendable (Notification) -> Void) -> any NSObjectProtocol {
        counts.withLock { $0.added += 1 }
        return super.addObserver(forName: name, object: object, queue: queue, using: block)
    }

    override func removeObserver(_ observer: Any) {
        counts.withLock { $0.removed += 1 }
        super.removeObserver(observer)
    }
}

@Test @MainActor func scopedTagNativeAdapterUsesPublicScopeSnapshotAndObserverLifecycle() {
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    let url = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    native.state.withLock { $0.urls = [url] }
    let source = SpotlightTagCandidates(query: native, notifications: notifications)
    var events: [TagMetadataQueryEvent] = []
    #expect(source.start(in: [tagQueryRoot], receive: { events.append($0) }))
    #expect(native.searchScopes as? [URL] == [tagQueryRoot])
    #expect(native.operationQueue === OperationQueue.main)
    #expect(native.predicate != nil)
    notifications.post(name: NSMetadataQuery.gatheringProgressNotification, object: native)
    notifications.post(name: NSMetadataQuery.didFinishGatheringNotification, object: native)
    #expect(events == [.gatheringProgress, .finishedGathering])
    #expect(source.snapshot(isCancelled: { false }) == [nil])
    #expect(native.state.withLock { $0.snapshotLog } == ["disable", "result:0:depth:1", "enable"])
    #expect(source.snapshot(isCancelled: { true }).isEmpty)
    #expect(native.state.withLock { $0.updateDepth } == 0)
    source.stop()
    source.stop()
    notifications.post(name: NSMetadataQuery.didUpdateNotification, object: native)
    notifications.post(name: NSMetadataQuery.didFinishGatheringNotification, object: native)
    #expect(events == [.gatheringProgress, .finishedGathering])
    #expect(native.state.withLock { $0.starts == 1 && $0.stops == 1 })
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
}

@Test @MainActor func scopedTagNativeAdapterFailedStartRemovesEveryObserver() async {
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    native.state.withLock { $0.startSucceeds = false }
    let source = SpotlightTagCandidates(query: native, notifications: notifications)
    let metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    do {
        _ = try await query.results(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
        Issue.record("Native failed start returned results")
    } catch { #expect(error as? TagMetadataQuery.Failure == .startFailed) }
    #expect(native.state.withLock { $0.starts == 1 && $0.stops == 1 })
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
    notifications.post(name: NSMetadataQuery.didFinishGatheringNotification, object: native)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
}

@Test @MainActor func scopedTagNativeAdapterDeinitStopsAndReleasesObserverCallback() {
    final class CallbackOwner {}
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    var source: SpotlightTagCandidates? = SpotlightTagCandidates(query: native, notifications: notifications)
    var owner: CallbackOwner? = CallbackOwner()
    weak var weakOwner = owner
    if let owner { #expect(source?.start(in: [tagQueryRoot], receive: { [owner] _ in _ = owner }) == true) }
    owner = nil
    #expect(weakOwner != nil)
    source = nil
    #expect(weakOwner == nil)
    #expect(native.state.withLock { $0.stops } == 1)
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
    notifications.post(name: NSMetadataQuery.didFinishGatheringNotification, object: native)
    #expect(native.state.withLock { $0.stops } == 1)
}
