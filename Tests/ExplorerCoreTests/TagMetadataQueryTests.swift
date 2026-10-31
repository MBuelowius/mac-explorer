import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

// Queries are injected and never start Spotlight. Selected boundary tests author temporary
// directories/symlinks and read their public path metadata, without contents or downloads.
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
    private(set) var snapshotLimits: [Int?] = []
    private(set) var retainedCounts: [Int] = []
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

    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot {
        snapshots += 1
        snapshotLimits.append(maximumEntries)
        let availableRawCount = values.count
        let snapshot = Array(values.prefix(maximumEntries ?? values.count))
        retainedCounts.append(snapshot.count)
        let action = duringSnapshot
        duringSnapshot = nil
        action?()
        return TagMetadataSnapshot(entries: isCancelled() ? [] : snapshot, availableRawCount: availableRawCount)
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
        var physicalReads: [URL] = []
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
        }, physicalURL: { url in
            self.state.withLock {
                $0.physicalReads.append(url)
                return url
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
    defer { query.cancel() }
    let task = try query.start(namedTag: "Green", in: [tagQueryRoot], maximumCandidateReads: 10_000)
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

@Test @MainActor func scopedTagQueryRepeatedProgressDefersCandidateReadsAndDeduplicatesTerminalBudget() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let c = tagQueryRoot.appendingPathComponent("c", isDirectory: false)
    let d = tagQueryRoot.appendingPathComponent("d", isDirectory: false)
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"], c: ["Tag"], d: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 3)
    await source.waitUntilStarted()

    // Repeated progress URLs must not spend the candidate budget; root validation is separate.
    for values in [[a, a, b], [b, a]] {
        source.values = values
        source.emit(.gatheringProgress)
        #expect(source.stops == 0 && source.observerCount == 3)
        #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot])
        #expect(metadata.state.withLock { $0.physicalReads } == [tagQueryRoot])
        #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    }

    source.values = [d, c, a, b, a]
    source.emit(.finishedGathering)
    let pendingWork = query.pendingMetadataWork
    let outcome = await task.result
    query.cancel()
    await pendingWork?.value
    let result = try outcome.get()
    #expect(result.urls == [a, b, c])
    #expect(result.completion == .candidateLimitReached)
    #expect(result.coverage == .partialIndexedCandidates)
    #expect(result.snapshotResultCount == 5 && result.duplicateURLCount == 1)
    #expect(result.unreadSnapshotCandidateCount == 1)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a, b, c])
    #expect(metadata.state.withLock { $0.physicalReads } == [tagQueryRoot, a, b, c])
    #expect(metadata.state.withLock { $0.tagReads } == [a, b, c])
    #expect(source.snapshots == 3 && source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagQueryCapsBeforeNextCandidateMetadataRead() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let c = tagQueryRoot.appendingPathComponent("c", isDirectory: false)
    source.values = [c, a, b]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"], c: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [a, b])
    #expect(result.completion == .candidateLimitReached)
    #expect(result.coverage == .partialIndexedCandidates)
    #expect(result.snapshotResultCount == 3 && result.unreadSnapshotCandidateCount == 1)
    #expect(result.candidateMetadataReadCount == 2)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a, b])
    #expect(metadata.state.withLock { $0.physicalReads } == [tagQueryRoot, a, b])
    #expect(metadata.state.withLock { $0.tagReads } == [a, b])
    #expect(source.stops == 1 && source.observerCount == 0)
}

@Test(arguments: [false, true]) @MainActor
func scopedTagQueryDistinguishesCapFromFinishedAtExactLimit(finished: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = [tagQueryRoot.appendingPathComponent("a", isDirectory: false)]
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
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
        defer { query.cancel() }
        do {
            _ = try await query.start(namedTag: "Tag", in: roots, maximumCandidateReads: cap).value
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
        defer { query.cancel() }
        do {
            _ = try await query.start(namedTag: "Tag", in: [root], maximumCandidateReads: 1).value
            Issue.record("Nonlocal root was accepted")
        } catch { #expect(error as? TagMetadataQuery.Failure == .invalidRoot(root)) }
        #expect(source.starts == 0)
        #expect(metadata.state.withLock { $0.locationReads.isEmpty })
    }
}

@Test @MainActor func scopedTagQueryRejectsNULRootsBeforeMetadataOrGathering() async throws {
    let invalid = [try #require(URL(string: "file:///not-read/Root%00suffix")),
                   URL(fileURLWithPath: "/not-read/Root\0suffix", isDirectory: true)]
    for root in invalid {
        let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
        let query = TagMetadataQuery(source: source, policy: metadata.policy())
        defer { query.cancel() }
        do {
            let task = try query.start(namedTag: "Tag", in: [root], maximumCandidateReads: 1)
            Issue.record("A root containing NUL was accepted")
            query.cancel()
            _ = await task.result
        } catch { #expect(error as? TagMetadataQuery.Failure == .invalidRoot(root)) }
        #expect(source.starts == 0 && source.observerCount == 0)
        #expect(metadata.state.withLock { $0.locationReads.isEmpty && $0.physicalReads.isEmpty && $0.tagReads.isEmpty })
    }
}

@Test @MainActor func scopedTagQueryRejectsNULCandidateAndPreservesLiteralPercent00() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let invalid = try #require(URL(string: "file:///tag-query-fixture/Root%00suffix"))
    let literal = tagQueryRoot.appendingPathComponent("Root%00suffix", isDirectory: false)
    source.values = [invalid, literal]
    metadata.state.withLock { $0.names[literal] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 10)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [literal])
    #expect(result.exclusions[.invalidResultURL] == 1 && result.duplicateURLCount == 0)
    #expect(result.candidateMetadataReadCount == 1)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, literal])
    #expect(metadata.state.withLock { $0.physicalReads } == [tagQueryRoot, literal])
    #expect(metadata.state.withLock { $0.tagReads } == [literal])
    #expect(source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagQueryKeepsFinishDeliveredWhileTakingSnapshot() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let url = tagQueryRoot.appendingPathComponent("final-batch", isDirectory: false)
    metadata.state.withLock { $0.names[url] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 10)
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
        defer { query.cancel() }
        do {
            _ = try await query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1).value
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
    defer { query.cancel() }
    do {
        _ = try await query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1).value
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
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot, tagQueryRoot], maximumCandidateReads: 2)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [a, b])
    #expect(result.duplicateURLCount == 2 && result.candidateMetadataReadCount == 2)
    #expect(result.completion == .finishedGathering)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a, b])
    #expect(source.roots == [tagQueryRoot])
}

@Test @MainActor func scopedTagQueryMapsCapturedPhysicalResultsBackToLogicalRoot() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let physicalRoot = URL(fileURLWithPath: "/tag-query-physical", isDirectory: true)
    let logicalFile = tagQueryRoot.appendingPathComponent("nested/a", isDirectory: false)
    let physicalFile = physicalRoot.appendingPathComponent("nested/a", isDirectory: false)
    source.values = [physicalFile, logicalFile]
    metadata.state.withLock { $0.names[physicalFile] = ["Tag"] }
    let injected = metadata.policy()
    let policy = TagMetadataReadPolicy(location: injected.location, physicalURL: { url in
        url.pathComponents.dropFirst(tagQueryRoot.pathComponents.count)
            .reduce(physicalRoot) { $0.appendingPathComponent($1, isDirectory: false) }
    }, tagNames: injected.tagNames)
    let query = TagMetadataQuery(source: source, policy: policy)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [logicalFile] && result.duplicateURLCount == 1)
    #expect(result.candidateMetadataReadCount == 1 && result.exclusions.isEmpty)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, logicalFile])
    #expect(metadata.state.withLock { $0.tagReads } == [physicalFile])
}

@Test(arguments: [false, true]) @MainActor
func scopedTagQueryEmptyMeansNoMatchAmongIndexedCandidates(hasCandidate: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = hasCandidate ? [tagQueryRoot.appendingPathComponent("untagged", isDirectory: false)] : []
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Absent", in: [tagQueryRoot], maximumCandidateReads: 10)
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
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 6)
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

@Test @MainActor func scopedTagQueryCancelledTaskDoesNotStartOrReadMetadata() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
    task.cancel()
    do { _ = try await task.value; Issue.record("Cancelled task returned results") }
    catch { #expect(error is CancellationError) }
    #expect(source.starts == 0 && source.stops == 0)
    #expect(metadata.state.withLock { $0.locationReads.isEmpty && $0.tagReads.isEmpty })
}

@Test @MainActor func scopedTagQueryExplicitCancellationBeforeStartPreventsReads() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    query.cancel()
    do {
        _ = try await query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1).value
        Issue.record("Cancelled query started")
    } catch { #expect(error is CancellationError) }
    #expect(source.starts == 0 && source.stops == 0)
    #expect(metadata.state.withLock { $0.locationReads.isEmpty })
}

@Test @MainActor func scopedTagQueryCancellationDuringRootReadCompletesBeforeReadReturns() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), pause = TagQueryPause()
    let policy = metadata.policy(locationPause: { _ in await pause.pause() })
    let query = TagMetadataQuery(source: source, policy: policy)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
    await pause.waitUntilReached()
    let pendingWork = try #require(query.pendingMetadataWork)
    task.cancel()
    do { _ = try await task.value; Issue.record("Cancelled validation returned results") }
    catch { #expect(error is CancellationError) }
    #expect(source.starts == 0 && source.observerCount == 0)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    await pause.release()
    await pendingWork.value
    #expect(source.starts == 0 && source.observerCount == 0)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty && $0.physicalReads.isEmpty })
}

@Test @MainActor func scopedTagQueryCancellationWhileGatheringStopsOnceAndIgnoresLateEvents() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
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
func scopedTagQueryCancellationDuringCandidateReadRejectsLateMetadata(pauseTags: Bool) async throws {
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
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    await pause.waitUntilReached()
    let pendingWork = try #require(query.pendingMetadataWork)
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
    await pendingWork.value
    source.emitLate(.finishedGathering)
    source.emitLate(.gatheringProgress)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a])
    #expect(metadata.state.withLock { $0.tagReads } == (pauseTags ? [a] : []))
    #expect(metadata.state.withLock { $0.physicalReads } == (pauseTags ? [tagQueryRoot, a] : [tagQueryRoot]))
    #expect(source.starts == 1 && source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagQueryStartFailureCleansUpAndCannotRestart() async {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.startSucceeds = false
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    do {
        _ = try await query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1).value
        Issue.record("Failed start returned results")
    } catch { #expect(error as? TagMetadataQuery.Failure == .startFailed) }
    source.emitLate(.finishedGathering)
    do {
        _ = try await query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1).value
        Issue.record("Single-use query restarted")
    } catch { #expect(error as? TagMetadataQuery.Failure == .alreadyUsed) }
    #expect(source.starts == 1 && source.stops == 1 && source.observerCount == 0 && source.snapshots == 0)
}

private enum TagQueryPathChange: CaseIterable, Sendable {
    case unchanged, ancestorOutside, rootOutside, ancestorInside
}

@Test(arguments: TagQueryPathChange.allCases) @MainActor
private func scopedTagQueryChecksNativePhysicalContainmentBeforeTags(change: TagQueryPathChange) async throws {
    let files = FileManager.default
    let fixture = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let root = fixture.appendingPathComponent("selected", isDirectory: true)
    let sub = root.appendingPathComponent("sub", isDirectory: true)
    let outside = fixture.appendingPathComponent("outside", isDirectory: true)
    let file = sub.appendingPathComponent("file", isDirectory: false)
    try files.createDirectory(at: sub, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: fixture) }
    try files.createDirectory(at: outside, withIntermediateDirectories: true)
    #expect(files.createFile(atPath: file.path, contents: nil))
    #expect(files.createFile(atPath: outside.appendingPathComponent("file", isDirectory: false).path, contents: nil))
    try files.createDirectory(at: outside.appendingPathComponent("sub", isDirectory: true), withIntermediateDirectories: true)
    #expect(files.createFile(atPath: outside.appendingPathComponent("sub/file", isDirectory: false).path, contents: nil))
    let source = InjectedTagCandidates(), tagReads = Mutex<[URL]>([])
    source.values = [file]
    let native = TagMetadataReadPolicy.native
    let policy = TagMetadataReadPolicy(location: native.location, physicalURL: native.physicalURL, tagNames: { url in
        tagReads.withLock { $0.append(url) }
        return ["Tag"]
    })
    let query = TagMetadataQuery(source: source, policy: policy)
    defer { query.cancel() }
    // Fail fixture setup directly if native root metadata is unavailable, rather than
    // awaiting a source-start event that a rejected root can never deliver.
    _ = try await policy.validateRoot(root)
    let task = try query.start(namedTag: "Tag", in: [root], maximumCandidateReads: 1)
    await source.waitUntilStarted() // The original root's physical anchor is already captured.
    switch change {
    case .unchanged:
        break
    case .ancestorOutside, .ancestorInside:
        let moved = root.appendingPathComponent("retired", isDirectory: true)
        try files.moveItem(at: sub, to: moved)
        try files.createSymbolicLink(at: sub, withDestinationURL: change == .ancestorOutside ? outside : moved)
    case .rootOutside:
        try files.moveItem(at: root, to: fixture.appendingPathComponent("retired", isDirectory: true))
        try files.createSymbolicLink(at: root, withDestinationURL: outside)
    }
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.candidateMetadataReadCount == 1 && result.unreadSnapshotCandidateCount == 0)
    #expect(source.roots == [root] && source.stops == 1 && source.observerCount == 0)
    switch change {
    case .ancestorOutside, .rootOutside:
        #expect(result.urls.isEmpty && result.exclusions == [.outsideRoots: 1])
        #expect(result.coverage == .partialIndexedCandidates && tagReads.withLock { $0.isEmpty })
    case .unchanged, .ancestorInside:
        #expect(result.urls == [file] && result.exclusions.isEmpty)
        #expect(result.coverage == .indexedCandidates)
        let physicalFile = try await native.physicalURL(file)
        #expect(tagReads.withLock { $0 } == [physicalFile])
        #expect(physicalFile.path.hasSuffix(change == .ancestorInside ? "/selected/retired/file" : "/selected/sub/file"))
    }
}

@Test @MainActor func scopedTagQueryOwnerReleaseCancelsPendingWaitAndSuppressesQueuedEvents() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = [tagQueryRoot.appendingPathComponent("late", isDirectory: false)]
    var owner: TagMetadataQuery? = TagMetadataQuery(source: source, policy: metadata.policy())
    weak var weakOwner = owner
    let task = try #require(owner).start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
    await source.waitUntilStarted()
    owner = nil
    #expect(weakOwner == nil)
    #expect(source.stops == 1 && source.observerCount == 0)
    do { _ = try await task.value; Issue.record("Released owner returned results") }
    catch { #expect(error is CancellationError) }
    source.emitLate(.finishedGathering)
    source.emitLate(.gatheringProgress)
    #expect(source.starts == 1 && source.stops == 1 && source.snapshots == 0)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot])
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
}

@Test(arguments: [false, true]) @MainActor
func scopedTagQueryFailedNativeResolutionNeverReadsTags(candidateFails: Bool) async throws {
    let files = FileManager.default
    let fixture = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let root = fixture.appendingPathComponent("selected", isDirectory: true)
    let missing = root.appendingPathComponent("missing", isDirectory: false)
    try files.createDirectory(at: fixture, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: fixture) }
    if candidateFails { try files.createDirectory(at: root, withIntermediateDirectories: false) }
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = [missing]
    let injected = metadata.policy()
    let policy = TagMetadataReadPolicy(location: injected.location,
                                       physicalURL: TagMetadataReadPolicy.native.physicalURL,
                                       tagNames: injected.tagNames)
    let query = TagMetadataQuery(source: source, policy: policy)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [root], maximumCandidateReads: 1)
    if candidateFails {
        await source.waitUntilStarted()
        source.emit(.finishedGathering)
        let result = try await task.value
        #expect(result.urls.isEmpty && result.exclusions == [.metadataReadFailed: 1])
        #expect(result.coverage == .partialIndexedCandidates && result.candidateMetadataReadCount == 1)
        #expect(source.starts == 1 && source.stops == 1)
    } else {
        do { _ = try await task.value; Issue.record("Unresolved root started gathering") }
        catch { #expect(error as? TagMetadataQuery.Failure == .unavailableRootMetadata(root)) }
        #expect(source.starts == 0 && source.stops == 0)
    }
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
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
        var syntheticCount: Int?
        var countReads = 0
        var countReadStopCounts: [Int] = []
        var resultVisits = 0
        var snapshotLog: [String] = []
        var startWaiter: CheckedContinuation<Void, Never>?
    }
    let state = Mutex(State())
    private let items: [NSMetadataItem]

    init(items: [NSMetadataItem] = []) {
        self.items = items
        super.init()
    }

    override func start() -> Bool {
        let (succeeds, waiter) = state.withLock {
            $0.starts += 1
            let waiter = $0.startWaiter
            $0.startWaiter = nil
            return ($0.startSucceeds, waiter)
        }
        waiter?.resume()
        return succeeds
    }

    @MainActor func waitUntilStarted() async {
        await withCheckedContinuation { continuation in
            state.withLock {
                if $0.starts > 0 { continuation.resume() }
                else { $0.startWaiter = continuation }
            }
        }
    }

    override func stop() { state.withLock { $0.stops += 1 } }
    override var resultCount: Int {
        state.withLock {
            $0.countReads += 1
            $0.countReadStopCounts.append($0.stops)
            return $0.syntheticCount ?? (items.count + $0.urls.count)
        }
    }
    override var results: [Any] {
        Issue.record("Adapter accessed the full native results array")
        return []
    }
    override func disableUpdates() { state.withLock { $0.updateDepth += 1; $0.snapshotLog.append("disable") } }
    override func enableUpdates() { state.withLock { $0.updateDepth -= 1; $0.snapshotLog.append("enable") } }
    override func result(at index: Int) -> Any {
        state.withLock {
            $0.resultVisits += 1
            $0.snapshotLog.append("result:\(index):depth:\($0.updateDepth)")
        }
        if index < items.count { return items[index] }
        // An unexpected native result must stay missing, with no path/attribute fallback.
        return state.withLock {
            let offset = index - items.count
            return offset < $0.urls.count ? $0.urls[offset] as Any : NSNull()
        }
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

@Test @MainActor func scopedTagNativeAdapterUsesPublicScopeSnapshotAndObserverLifecycle() throws {
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    let url = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    native.state.withLock { $0.urls = [url] }
    let source = SpotlightTagCandidates(query: native, notifications: notifications)
    var events: [TagMetadataQueryEvent] = []
    let started = source.start(in: [tagQueryRoot], receive: { events.append($0) })
    #expect(started)
    #expect(native.searchScopes as? [URL] == [tagQueryRoot])
    #expect(native.operationQueue === OperationQueue.main)
    let predicate = try #require(native.predicate)
    #expect(predicate.evaluate(with: [NSMetadataItemFSNameKey: "folder"]))
    #expect(!predicate.evaluate(with: [NSMetadataItemFSNameKey: ""]))
    notifications.post(name: Notification.Name.NSMetadataQueryGatheringProgress, object: native)
    notifications.post(name: Notification.Name.NSMetadataQueryDidFinishGathering, object: native)
    #expect(events == [.gatheringProgress, .finishedGathering])
    #expect(source.snapshot(maximumEntries: nil, isCancelled: { false }).entries == [nil])
    #expect(native.state.withLock { $0.snapshotLog } == ["disable", "result:0:depth:1", "enable"])
    #expect(source.snapshot(maximumEntries: nil, isCancelled: { true }).entries.isEmpty)
    #expect(native.state.withLock { $0.updateDepth } == 0)
    source.stop()
    source.stop()
    notifications.post(name: Notification.Name.NSMetadataQueryDidUpdate, object: native)
    notifications.post(name: Notification.Name.NSMetadataQueryDidFinishGathering, object: native)
    #expect(events == [.gatheringProgress, .finishedGathering])
    #expect(native.state.withLock { $0.starts == 1 && $0.stops == 1 })
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
}

@Test @MainActor func scopedTagNativeAdapterMapsPublicMetadataItemFolderPath() throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: folder) }
    // NSMetadata.h declares initWithURL: and valueForAttribute:. No attribute values are
    // fabricated here: the adapter must extract an existing folder's real public URL.
    let item = try #require(NSMetadataItem(url: folder))
    let itemPath = try #require(item.value(forAttribute: NSMetadataItemPathKey) as? String)
    let itemURL = item.value(forAttribute: NSMetadataItemURLKey) as? URL
        ?? URL(fileURLWithPath: itemPath, isDirectory: false)
    #expect(itemURL.isFileURL && itemURL.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)
    let native = TagQueryNativeSpy(items: [item]), notifications = TagQueryNotifications()
    let source = SpotlightTagCandidates(query: native, notifications: notifications)
    let started = source.start(in: [folder], receive: { _ in })
    #expect(started)
    defer { source.stop() }
    #expect(source.snapshot(maximumEntries: nil, isCancelled: { false }).entries == [itemURL])
    #expect(native.state.withLock { $0.snapshotLog } == ["disable", "result:0:depth:1", "enable"])
}

@Test @MainActor func scopedTagQueryOwnerReleaseStopsNativeQueryAndRemovesObserversDuringPendingWait() async throws {
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    let source = SpotlightTagCandidates(query: native, notifications: notifications)
    let metadata = InjectedTagMetadata()
    var owner: TagMetadataQuery? = TagMetadataQuery(source: source, policy: metadata.policy())
    weak var weakOwner = owner
    let task = try #require(owner).start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
    let completions = Mutex(0)
    let waiter = Task { @MainActor in
        do { _ = try await task.value; Issue.record("Released native owner returned results") }
        catch { #expect(error is CancellationError) }
        completions.withLock { $0 += 1 }
    }
    await native.waitUntilStarted()
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 0 })
    #expect(completions.withLock { $0 } == 0)
    // Withhold finish while releasing the PUBLIC owner, not the retained native adapter.
    owner = nil
    #expect(weakOwner == nil)
    #expect(native.state.withLock { $0.starts == 1 && $0.stops == 1 })
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
    await waiter.value
    #expect(completions.withLock { $0 } == 1)
    notifications.post(name: Notification.Name.NSMetadataQueryDidFinishGathering, object: native)
    notifications.post(name: Notification.Name.NSMetadataQueryDidUpdate, object: native)
    #expect(completions.withLock { $0 } == 1)
    #expect(native.state.withLock { $0.stops == 1 && $0.snapshotLog.isEmpty })
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
}

@Test @MainActor func scopedTagNativeAdapterFailedStartRemovesEveryObserver() async {
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    native.state.withLock { $0.startSucceeds = false }
    let source = SpotlightTagCandidates(query: native, notifications: notifications)
    let metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    do {
        _ = try await query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1).value
        Issue.record("Native failed start returned results")
    } catch { #expect(error as? TagMetadataQuery.Failure == .startFailed) }
    #expect(native.state.withLock { $0.starts == 1 && $0.stops == 1 })
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
    notifications.post(name: Notification.Name.NSMetadataQueryDidFinishGathering, object: native)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
}

@Test @MainActor func scopedTagNativeAdapterDeinitStopsAndReleasesObserverCallback() {
    final class CallbackOwner {}
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications()
    var source: SpotlightTagCandidates? = SpotlightTagCandidates(query: native, notifications: notifications)
    var owner: CallbackOwner? = CallbackOwner()
    weak var weakOwner = owner
    if let owner {
        let started = source?.start(in: [tagQueryRoot], receive: { [owner] _ in _ = owner })
        #expect(started == true)
    }
    owner = nil
    #expect(weakOwner != nil)
    source = nil
    #expect(weakOwner == nil)
    #expect(native.state.withLock { $0.stops } == 1)
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
    notifications.post(name: Notification.Name.NSMetadataQueryDidFinishGathering, object: native)
    #expect(native.state.withLock { $0.stops } == 1)
}

@Test @MainActor func scopedTagBoundedQueryRejectsIndependentInvalidLimitsBeforeIO() async {
    for (reads, entries) in [(0, 2), (-1, 2), (2, 0), (2, -1)] {
        let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
        let query = TagMetadataQuery(source: source, policy: metadata.policy())
        do {
            let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                                       maximumCandidateReads: reads, maximumSnapshotEntries: entries)
            query.cancel()
            _ = await task.result
            Issue.record("Invalid bounded query was accepted")
        } catch {
            if reads <= 0 {
                #expect(error as? TagMetadataQuery.Failure == .invalidCandidateLimit)
            } else {
                #expect(error as? TagMetadataQuery.SnapshotLimitError == .invalidMaximumSnapshotEntries)
            }
        }
        #expect(source.starts == 0 && source.snapshots == 0 && source.stops == 0)
        #expect(metadata.state.withLock {
            $0.locationReads.isEmpty && $0.physicalReads.isEmpty && $0.tagReads.isEmpty
        })
    }
}

@Test(arguments: [0, 1, 2, 3, 1_000_000]) @MainActor
func scopedTagNativeSnapshotVisitsOnlyCappedRawSlots(available: Int) {
    let native = TagQueryNativeSpy()
    native.state.withLock { $0.syntheticCount = available }
    let source = SpotlightTagCandidates(query: native)
    let snapshot = source.snapshot(maximumEntries: 2, isCancelled: { false })
    #expect(snapshot.availableRawCount == available)
    #expect(snapshot.entries.count == min(available, 2))
    #expect(snapshot.entries.allSatisfy { $0 == nil })
    #expect(native.state.withLock { $0.countReads == 1 && $0.resultVisits == min(available, 2) })
    #expect(native.state.withLock { $0.updateDepth == 0 && $0.starts == 0 })
    #expect(native.state.withLock { $0.snapshotLog.first == "disable" && $0.snapshotLog.last == "enable" })
}

@Test @MainActor func scopedTagNativeSnapshotCancellationChecksBeforeEachIndexedAccess() {
    let native = TagQueryNativeSpy()
    native.state.withLock { $0.syntheticCount = 1_000_000 }
    let source = SpotlightTagCandidates(query: native)
    let snapshot = source.snapshot(maximumEntries: 10, isCancelled: {
        native.state.withLock { $0.resultVisits == 2 }
    })
    #expect(snapshot.availableRawCount == 1_000_000 && snapshot.entries.count == 2)
    #expect(native.state.withLock { $0.resultVisits == 2 && $0.countReads == 1 && $0.updateDepth == 0 })
    #expect(native.state.withLock { $0.snapshotLog } == [
        "disable", "result:0:depth:1", "result:1:depth:1", "enable"
    ])
}

@Test(arguments: [false, true]) @MainActor
func scopedTagNativeCancelledSnapshotDoesNotPreallocateRawResults(bounded: Bool) {
    let native = TagQueryNativeSpy()
    native.state.withLock { $0.syntheticCount = 1_000_000 }
    let source = SpotlightTagCandidates(query: native)
    let snapshot = source.snapshot(maximumEntries: bounded ? 1_000_000 : nil, isCancelled: { true })
    #expect(snapshot.availableRawCount == 1_000_000)
    #expect(snapshot.entries.isEmpty && snapshot.entries.capacity == 0)
    #expect(native.state.withLock { $0.countReads == 1 && $0.resultVisits == 0 && $0.updateDepth == 0 })
    #expect(native.state.withLock { $0.snapshotLog } == ["disable", "enable"])
}

@Test @MainActor func scopedTagBoundedCountsDescribeOnlyRetainedEntries() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let alias = URL(fileURLWithPath: "/tag-query-fixture/sub/../a", isDirectory: false)
    let invalid = try #require(URL(string: "https://example.com/item"))
    let outside = URL(fileURLWithPath: "/elsewhere/a", isDirectory: false)
    source.values = [nil, invalid, outside, a, alias, a, b, b, nil, outside]
    metadata.state.withLock { $0.names[a] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 1, maximumSnapshotEntries: 7)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [a] && result.completion == .candidateLimitReached)
    #expect(result.snapshotResultCount == 7 && result.duplicateURLCount == 2)
    #expect(result.candidateMetadataReadCount == 1 && result.unreadSnapshotCandidateCount == 1)
    #expect(result.exclusions == [.missingResultURL: 1, .invalidResultURL: 1, .outsideRoots: 1])
    #expect(result.snapshotExtent.availableRawCount == 10 && result.snapshotExtent.retainedCount == 7)
    #expect(result.snapshotExtent.isTruncated && result.snapshotExtent.unretainedUniqueCandidateCount == nil)
    #expect(result.coverage == .partialIndexedCandidates)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a])
    #expect(metadata.state.withLock { $0.tagReads } == [a])
}

@Test(arguments: [0, 1, 2, 3]) @MainActor
func scopedTagBoundedSelectionSortsRetainedPrefixAndLegacySortsFullSnapshot(mode: Int) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let y = tagQueryRoot.appendingPathComponent("y", isDirectory: false)
    let z = tagQueryRoot.appendingPathComponent("z", isDirectory: false)
    source.values = mode == 1 ? [y, z, a] : mode == 2 ? [a, z, y] : [z, y, a]
    metadata.state.withLock { $0.names = [a: ["Tag"], y: ["Tag"], z: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try mode == 3
        ? query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1)
        : query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1, maximumSnapshotEntries: 2)
    await source.waitUntilStarted()
    source.emit(.gatheringProgress)
    let result = try await task.value
    let expected = mode < 2 ? y : a
    #expect(result.urls == [expected])
    #expect(metadata.state.withLock { $0.tagReads } == [expected])
    #expect(result.completion == .candidateLimitReached)
    #expect(result.snapshotResultCount == (mode == 3 ? 3 : 2))
    #expect(result.snapshotExtent.isTruncated == (mode != 3))
    #expect(result.snapshotExtent.unretainedUniqueCandidateCount == (mode == 3 ? 0 : nil))
    #expect(source.snapshotLimits == [mode == 3 ? nil : 2])
}

@Test(arguments: [0, 1, 2, 3, 4]) @MainActor
func scopedTagBoundedBelowReadThresholdWaitsForFinishEvenWhenTruncated(mode: Int) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let outside = URL(fileURLWithPath: "/outside", isDirectory: false)
    let fixtures: [[URL?]] = [[], [a], [a, a, b], [nil, nil, a], [outside, outside, a]]
    source.values = fixtures[mode]
    metadata.state.withLock { $0.names[a] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 4, maximumSnapshotEntries: 2)
    await source.waitUntilStarted()
    for _ in 0..<3 {
        source.emit(.gatheringProgress)
        #expect(source.stops == 0)
        #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot])
        #expect(metadata.state.withLock { $0.physicalReads } == [tagQueryRoot])
        #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    }
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.completion == .finishedGathering && result.unreadSnapshotCandidateCount == 0)
    #expect(result.candidateMetadataReadCount == (mode == 1 || mode == 2 ? 1 : 0))
    #expect(result.snapshotExtent.availableRawCount == fixtures[mode].count)
    #expect(result.snapshotExtent.retainedCount == min(fixtures[mode].count, 2))
    #expect(result.snapshotExtent.isTruncated == (mode >= 2))
    #expect(result.coverage == (mode >= 2 ? .partialIndexedCandidates : .indexedCandidates))
    #expect(source.retainedCounts.allSatisfy { $0 <= 2 })
    #expect(source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagBoundedReentrantFinishUsesOnlyCappedReplacementCounts() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    source.values = [a, a, a, a, a]
    metadata.state.withLock { $0.names[b] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 10, maximumSnapshotEntries: 2)
    await source.waitUntilStarted()
    source.duringSnapshot = { [weak source] in
        source?.values = [nil, b, b]
        source?.emit(.finishedGathering)
    }
    source.emit(.gatheringProgress)
    let result = try await task.value
    #expect(result.urls == [b] && result.completion == .finishedGathering)
    #expect(result.snapshotResultCount == 2 && result.duplicateURLCount == 0)
    #expect(result.exclusions == [.missingResultURL: 1])
    #expect(result.snapshotExtent.availableRawCount == 3 && result.snapshotExtent.isTruncated)
    #expect(source.snapshotLimits == [2, 2] && source.retainedCounts == [2, 2])
    #expect(metadata.state.withLock { $0.tagReads } == [b])
    #expect(source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor func scopedTagBoundedProgressReadsOnlyAfterRetainedUniqueThreshold() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let hidden = tagQueryRoot.appendingPathComponent("hidden", isDirectory: false)
    source.values = [a, a, a, a, hidden]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"], hidden: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 2, maximumSnapshotEntries: 4)
    await source.waitUntilStarted()
    for _ in 0..<3 {
        source.emit(.gatheringProgress)
        #expect(source.stops == 0 && metadata.state.withLock { $0.tagReads.isEmpty })
        #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot])
    }
    source.values = [b, a, a, nil, hidden]
    source.emit(.gatheringProgress)
    let result = try await task.value
    #expect(result.urls == [a, b] && result.completion == .candidateLimitReached)
    #expect(result.snapshotResultCount == 4 && result.duplicateURLCount == 1)
    #expect(result.exclusions == [.missingResultURL: 1] && result.candidateMetadataReadCount == 2)
    #expect(result.snapshotExtent.availableRawCount == 5 && result.snapshotExtent.isTruncated)
    #expect(metadata.state.withLock { $0.tagReads } == [a, b])
    #expect(source.snapshots == 4 && source.stops == 1 && source.observerCount == 0)
}

@Test(arguments: [0, 1, 2, 3]) @MainActor
func scopedTagBoundedFinishedExtentDistinguishesExactAndTruncatedSnapshots(count: Int) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let urls = ["a", "b", "c"].map { tagQueryRoot.appendingPathComponent($0, isDirectory: false) }
    source.values = Array(urls.prefix(count))
    metadata.state.withLock { state in
        for url in urls { state.names[url] = ["Tag"] }
    }
    let query = TagMetadataQuery(source: source, policy: metadata.policy())
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 10, maximumSnapshotEntries: 2)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == Array(urls.prefix(min(count, 2))))
    #expect(result.exclusions.isEmpty && result.completion == .finishedGathering)
    #expect(result.snapshotResultCount == min(count, 2) && result.duplicateURLCount == 0)
    #expect(result.candidateMetadataReadCount == min(count, 2) && result.unreadSnapshotCandidateCount == 0)
    #expect(result.snapshotExtent.availableRawCount == count)
    #expect(result.snapshotExtent.retainedCount == min(count, 2))
    #expect(result.snapshotExtent.isTruncated == (count > 2))
    #expect(result.snapshotExtent.unretainedUniqueCandidateCount == (count > 2 ? nil : 0))
    #expect(result.coverage == (count > 2 ? .partialIndexedCandidates : .indexedCandidates))
}

@Test @MainActor func scopedTagResultOldInitializerDefaultsToUntruncatedCapturedSnapshot() {
    let result = TagMetadataQuery.Result(
        urls: [], completion: .finishedGathering, snapshotResultCount: 4,
        duplicateURLCount: 1, candidateMetadataReadCount: 3,
        unreadSnapshotCandidateCount: 0, exclusions: [:]
    )
    #expect(result.snapshotExtent.availableRawCount == 4 && result.snapshotExtent.retainedCount == 4)
    #expect(!result.snapshotExtent.isTruncated && result.snapshotExtent.unretainedUniqueCandidateCount == 0)
    #expect(result.coverage == .indexedCandidates)
}

@Test @MainActor func scopedTagBoundedPhysicalAliasesAndCloudExclusionsStayWithinRetainedScope() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    let physicalRoot = URL(fileURLWithPath: "/tag-query-physical", isDirectory: true)
    let logicalFile = tagQueryRoot.appendingPathComponent("nested/a", isDirectory: false)
    let physicalFile = physicalRoot.appendingPathComponent("nested/a", isDirectory: false)
    let standardizedAlias = URL(fileURLWithPath: "/tag-query-fixture/nested/sub/../a", isDirectory: false)
    let cloud = tagQueryRoot.appendingPathComponent("cloud", isDirectory: false)
    let outside = URL(fileURLWithPath: "/outside/a", isDirectory: false)
    let invalid = try #require(URL(string: "file://remote.example/a"))
    source.values = [physicalFile, logicalFile, standardizedAlias, cloud, outside, invalid, nil, nil]
    metadata.state.withLock {
        $0.names[physicalFile] = ["Tag"]
        $0.locations[cloud] = .init(isDirectory: false, isLocalVolume: true,
                                    isUbiquitous: true, isSymbolicLink: false)
    }
    let injected = metadata.policy()
    let policy = TagMetadataReadPolicy(location: injected.location, physicalURL: { url in
        url.pathComponents.dropFirst(tagQueryRoot.pathComponents.count)
            .reduce(physicalRoot) { $0.appendingPathComponent($1, isDirectory: false) }
    }, tagNames: injected.tagNames)
    let query = TagMetadataQuery(source: source, policy: policy)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 4, maximumSnapshotEntries: 7)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.urls == [logicalFile] && result.duplicateURLCount == 2)
    #expect(result.snapshotResultCount == 7 && result.candidateMetadataReadCount == 2)
    #expect(result.unreadSnapshotCandidateCount == 0 && result.completion == .finishedGathering)
    #expect(result.exclusions == [
        .ubiquitousItem: 1, .outsideRoots: 1, .invalidResultURL: 1, .missingResultURL: 1
    ])
    #expect(result.snapshotExtent.availableRawCount == 8 && result.snapshotExtent.isTruncated)
    #expect(result.snapshotExtent.unretainedUniqueCandidateCount == nil)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, cloud, logicalFile])
    #expect(metadata.state.withLock { $0.tagReads } == [physicalFile])
}

@Test(arguments: [false, true]) @MainActor
func scopedTagBoundedCollectionCancellationOrOwnerReleaseRejectsLateEvents(releaseOwner: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    source.values = [nil, nil, nil]
    var owner: TagMetadataQuery? = TagMetadataQuery(source: source, policy: metadata.policy())
    weak var weakOwner = owner
    let task = try #require(owner).start(namedTag: "Tag", in: [tagQueryRoot],
                                        maximumCandidateReads: 4, maximumSnapshotEntries: 2)
    await source.waitUntilStarted()
    source.duringSnapshot = {
        if releaseOwner { owner = nil }
        else { task.cancel() }
    }
    source.emit(.gatheringProgress)
    do { _ = try await task.value; Issue.record("Cancelled bounded collection returned results") }
    catch { #expect(error is CancellationError) }
    if releaseOwner { #expect(weakOwner == nil) }
    source.emitLate(.finishedGathering)
    source.emitLate(.gatheringProgress)
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot])
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    owner?.cancel()
}

@Test @MainActor func scopedTagBoundedPausedPolicyCancellationDrainsWithoutNextRead() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), pause = TagQueryPause()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    source.values = [b, a, nil]
    let query = TagMetadataQuery(source: source, policy: metadata.policy(tagPause: { _ in await pause.pause() }))
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot],
                               maximumCandidateReads: 2, maximumSnapshotEntries: 2)
    await source.waitUntilStarted()
    source.emit(.finishedGathering)
    await pause.waitUntilReached()
    let pending = try #require(query.pendingMetadataWork)
    task.cancel()
    do { _ = try await task.value; Issue.record("Cancelled policy returned results") }
    catch { #expect(error is CancellationError) }
    await pause.release()
    await pending.value
    source.emitLate(.finishedGathering)
    #expect(metadata.state.withLock { $0.tagReads } == [a])
    #expect(metadata.state.withLock { $0.locationReads } == [tagQueryRoot, a])
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
}

@MainActor private final class InjectedGatheringDeadline {
    private(set) var durations: [Duration] = []
    private(set) var tasks: [Task<Void, Never>] = []
    private var expirations: [@MainActor () -> Void] = []

    func arm(_ duration: Duration, expire: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        durations.append(duration)
        expirations.append(expire)
        let task = Task<Void, Never> {}
        tasks.append(task)
        return task
    }

    // Retain callbacks deliberately: cancellation must also reject already queued expiry.
    func expire(_ index: Int = 0) { expirations[index]() }
}

@Test(arguments: [false, true]) @MainActor
func scopedTagNoGatheringBudgetNeverArmsDeadline(explicitNil: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    let task = try explicitNil
        ? query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2, gatheringDuration: nil)
        : query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2)
    await source.waitUntilStarted()
    source.emit(.gatheringProgress)
    #expect(deadline.durations.isEmpty && source.stops == 0)
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    source.emit(.finishedGathering)
    let result = try await task.value
    #expect(result.completion == .finishedGathering && result.coverage == .indexedCandidates)
}

@Test(arguments: [Duration.zero, .seconds(-1)]) @MainActor
func scopedTagRejectsNonpositiveGatheringDurationBeforeAnyWork(_ duration: Duration) {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    #expect(throws: TagMetadataQuery.Failure.invalidGatheringDuration) {
        try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 2,
                        maximumSnapshotEntries: 3, gatheringDuration: duration)
    }
    #expect(source.starts == 0 && source.snapshots == 0 && source.stops == 0)
    #expect(deadline.durations.isEmpty)
    #expect(metadata.state.withLock { $0.locationReads.isEmpty && $0.physicalReads.isEmpty && $0.tagReads.isEmpty })
}

@Test(arguments: [false, true]) @MainActor
func scopedTagGatheringExpiryCapturesCurrentBelowCapSnapshot(empty: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                              maximumSnapshotEntries: 10, gatheringDuration: .seconds(15))
    await source.waitUntilStarted()
    #expect(deadline.durations == [.seconds(15)])
    // No progress event is required, and the snapshot must include the current batch.
    source.values = empty ? [] : [b, a, a]
    deadline.expire()
    let result = try await task.value
    #expect(result.completion == .gatheringTimedOut && result.coverage == .partialIndexedCandidates)
    #expect(result.urls == (empty ? [] : [a]))
    #expect(result.exclusions.isEmpty && !result.snapshotExtent.isTruncated)
    #expect(result.candidateMetadataReadCount == (empty ? 0 : 2))
    #expect(result.duplicateURLCount == (empty ? 0 : 1))
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
    #expect(deadline.tasks.allSatisfy { $0.isCancelled })
    deadline.expire()
    source.emitLate(.finishedGathering)
    #expect(source.snapshots == 1 && source.stops == 1)
}

@Test @MainActor func scopedTagGatheringExpiryKeepsRawTruncationAndInspectionCaps() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    let c = tagQueryRoot.appendingPathComponent("c", isDirectory: false)
    source.values = [b, a, a, c, tagQueryRoot.appendingPathComponent("tail", isDirectory: false)]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"], c: ["Tag"]] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1,
                              maximumSnapshotEntries: 4, gatheringDuration: .seconds(15))
    await source.waitUntilStarted()
    deadline.expire()
    let result = try await task.value
    #expect(result.completion == .gatheringTimedOut && result.snapshotExtent.isTruncated)
    #expect(result.coverage == .partialIndexedCandidates && result.urls == [a])
    #expect(result.snapshotExtent == .init(availableRawCount: 5, retainedCount: 4))
    #expect(result.duplicateURLCount == 1 && result.unreadSnapshotCandidateCount == 2)
    #expect(metadata.state.withLock { $0.tagReads } == [a])
    #expect(source.snapshotLimits == [4])
}

@Test @MainActor func scopedTagGatheringBudgetStartsAfterValidationAndEndsBeforeInspection() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    let validation = TagQueryPause(), inspection = TagQueryPause()
    let url = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    source.values = [url]
    metadata.state.withLock { $0.names[url] = ["Tag"] }
    let policy = metadata.policy(locationPause: { url in
        if url == tagQueryRoot { await validation.pause() }
    }, tagPause: { _ in await inspection.pause() })
    let query = TagMetadataQuery(source: source, policy: policy, gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                              gatheringDuration: .seconds(15))
    await validation.waitUntilReached()
    #expect(deadline.durations.isEmpty && source.starts == 0)
    await validation.release()
    await source.waitUntilStarted()
    #expect(deadline.durations == [.seconds(15)])
    source.emit(.finishedGathering)
    await inspection.waitUntilReached()
    let worker = query.pendingMetadataWork
    #expect(deadline.tasks.allSatisfy { $0.isCancelled })
    deadline.expire()
    source.emitLate(.gatheringProgress)
    #expect(source.snapshots == 1)
    await inspection.release()
    let result = try await task.value
    await worker?.value
    #expect(result.completion == .finishedGathering && result.urls == [url])
}

@Test(arguments: ["finish", "cap", "cancel", "caller", "owner", "startFailure"]) @MainActor
func scopedTagGatheringDeadlineCleanupRejectsLateExpiry(_ exit: String) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    source.startSucceeds = exit != "startFailure"
    var owner: TagMetadataQuery? = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    weak var weakOwner = owner
    let task = try #require(owner).start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 1,
                                       gatheringDuration: .seconds(15))
    await source.waitUntilStarted()
    switch exit {
    case "finish": source.emit(.finishedGathering)
    case "cap":
        source.values = [tagQueryRoot.appendingPathComponent("a", isDirectory: false)]
        source.emit(.gatheringProgress)
    case "caller": task.cancel()
    case "owner": owner = nil
    case "cancel": owner?.cancel()
    default: break
    }
    if exit != "startFailure" {
        // Caller cancellation must beat a deadline even before its actor cleanup executes.
        deadline.expire()
    }
    let outcome = await task.result
    let snapshots = source.snapshots
    if exit != "startFailure" { deadline.expire() }
    source.emitLate(.finishedGathering)
    #expect(source.snapshots == snapshots && source.stops == 1 && source.observerCount == 0)
    #expect(deadline.tasks.allSatisfy { $0.isCancelled })
    if exit == "startFailure" {
        #expect(deadline.durations.isEmpty)
        if case .failure(let error) = outcome { #expect(error as? TagMetadataQuery.Failure == .startFailed) }
        else { Issue.record("Failed start delivered success") }
    } else if exit == "finish" || exit == "cap" {
        let result = try outcome.get()
        #expect(result.completion == (exit == "finish" ? .finishedGathering : .candidateLimitReached))
    } else {
        if case .failure(let error) = outcome { #expect(error is CancellationError) }
        else { Issue.record("Cancelled request delivered success") }
    }
    if exit == "owner" { #expect(weakOwner == nil) }
    owner?.cancel()
}

@Test(arguments: [false, true]) @MainActor
func scopedTagGatheringExpiryDuringSnapshotDefersCaptureAndRejectsReentrantFinish(_ secondSnapshot: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    let url = tagQueryRoot.appendingPathComponent("final", isDirectory: false)
    metadata.state.withLock { $0.names[url] = ["Tag"] }
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                              maximumSnapshotEntries: 3, gatheringDuration: .seconds(15))
    await source.waitUntilStarted()
    let expire: @MainActor () -> Void = { [weak source] in
        source?.values = [url]
        deadline.expire()
        source?.emitLate(.finishedGathering)
    }
    source.duringSnapshot = { [weak source] in
        if secondSnapshot {
            source?.duringSnapshot = expire
            source?.emit(.finishedGathering)
        } else { expire() }
    }
    source.emit(.gatheringProgress)
    let result = try await task.value
    #expect(result.completion == .gatheringTimedOut && result.urls == [url])
    #expect(source.snapshots == (secondSnapshot ? 3 : 2) && source.stops == 1)
    #expect(deadline.tasks.allSatisfy { $0.isCancelled })
}

@Test @MainActor func scopedTagNativeGatheringExpiryStopsBeforeReadingRetainedResults() async throws {
    let native = TagQueryNativeSpy(), notifications = TagQueryNotifications(), deadline = InjectedGatheringDeadline()
    native.state.withLock { $0.syntheticCount = 2 }
    let metadata = InjectedTagMetadata()
    let query = TagMetadataQuery(source: SpotlightTagCandidates(query: native, notifications: notifications),
                                 policy: metadata.policy(), gatheringDeadline: deadline.arm)
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                              maximumSnapshotEntries: 1, gatheringDuration: .seconds(15))
    await native.waitUntilStarted()
    deadline.expire()
    let result = try await task.value
    #expect(result.completion == .gatheringTimedOut && result.snapshotExtent.isTruncated)
    #expect(result.snapshotExtent == .init(availableRawCount: 2, retainedCount: 1))
    #expect(result.exclusions == [.missingResultURL: 1])
    #expect(native.state.withLock { $0.countReadStopCounts } == [1])
    #expect(native.state.withLock { $0.resultVisits == 1 && $0.updateDepth == 0 && $0.stops == 1 })
    #expect(notifications.counts.withLock { $0.added == 3 && $0.removed == 3 })
    notifications.post(name: .NSMetadataQueryDidFinishGathering, object: native)
    deadline.expire()
    #expect(native.state.withLock { $0.countReads == 1 && $0.stops == 1 })
}

@Test(arguments: [false, true]) @MainActor
func scopedTagGatheringExpirySnapshotCancellationOrOwnerReleaseWins(releaseOwner: Bool) async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), deadline = InjectedGatheringDeadline()
    source.values = [tagQueryRoot.appendingPathComponent("a", isDirectory: false)]
    var owner: TagMetadataQuery? = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: deadline.arm)
    weak var weakOwner = owner
    let task = try #require(owner).start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                                       gatheringDuration: .seconds(15))
    await source.waitUntilStarted()
    source.duringSnapshot = {
        if releaseOwner { owner = nil }
        else { task.cancel() }
        deadline.expire()
        source.emitLate(.finishedGathering)
    }
    deadline.expire()
    let outcome = await task.result
    if case .failure(let error) = outcome { #expect(error is CancellationError) }
    else { Issue.record("Cancelled timeout snapshot delivered success") }
    if releaseOwner { #expect(weakOwner == nil) }
    #expect(metadata.state.withLock { $0.tagReads.isEmpty })
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
    #expect(deadline.tasks.allSatisfy { $0.isCancelled })
    owner?.cancel()
}

@Test @MainActor func scopedTagGatheringDeadlineCanExpireWhileBeingArmedWithoutLeakingTask() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata()
    var deadline: Task<Void, Never>?
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: { _, expire in
        expire()
        let task = Task<Void, Never> {}
        deadline = task
        return task
    })
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                              gatheringDuration: .seconds(15))
    let result = try await task.value
    #expect(result.completion == .gatheringTimedOut && result.coverage == .partialIndexedCandidates)
    #expect(deadline?.isCancelled == true)
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
}

@Test @MainActor
func scopedTagExpiryRunsInsideItsCancelledDeadlineTaskAndRetainsPartialMatches() async throws {
    let source = InjectedTagCandidates(), metadata = InjectedTagMetadata(), firing = TagQueryPause()
    let a = tagQueryRoot.appendingPathComponent("a", isDirectory: false)
    let b = tagQueryRoot.appendingPathComponent("b", isDirectory: false)
    source.values = [b, a]
    metadata.state.withLock { $0.names = [a: ["Tag"], b: ["Tag"]] }
    var deadline: Task<Void, Never>?
    var cancelledWhileFiring = false
    let query = TagMetadataQuery(source: source, policy: metadata.policy(), gatheringDeadline: { _, expire in
        let task = Task { @MainActor in
            await firing.pause()
            expire()
            cancelledWhileFiring = Task.isCancelled
        }
        deadline = task
        return task
    })
    defer { query.cancel() }
    let task = try query.start(namedTag: "Tag", in: [tagQueryRoot], maximumCandidateReads: 5,
                              maximumSnapshotEntries: 4, gatheringDuration: .seconds(15))
    await source.waitUntilStarted()
    await firing.waitUntilReached()
    await firing.release()
    let result = try await task.value
    await deadline?.value
    #expect(cancelledWhileFiring && deadline?.isCancelled == true)
    #expect(result.completion == .gatheringTimedOut && result.coverage == .partialIndexedCandidates)
    #expect(result.urls == [a, b] && result.candidateMetadataReadCount == 2)
    #expect(metadata.state.withLock { $0.tagReads } == [a, b])
    #expect(source.snapshots == 1 && source.stops == 1 && source.observerCount == 0)
}
