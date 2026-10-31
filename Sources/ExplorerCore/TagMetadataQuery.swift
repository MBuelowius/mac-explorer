import Foundation
import Synchronization

/// A single-use, scoped Spotlight candidate query followed by exact Finder tag-name checks.
///
/// Retain this owner while awaiting the task returned by `start`. Releasing the owner,
/// cancelling that task or calling `cancel()` stops the query and rejects pending/late results.
/// No file contents or downloads are used.
/// Roots must be explicit local directories with readable public locality metadata; recognized
/// ubiquitous roots and symbolic-link roots are rejected. Other file providers are not all detectable.
///
/// Coverage always depends on Spotlight indexing, exclusions, permissions and supported volumes.
/// Empty results mean no matches among inspected indexed candidates, not no matching files.
/// This is a scoped macOS adaptation of the upstream named-tag index concept, not global parity.
/// Upstream: files-community/Files at 37506839c60b405b5d6c4966052666842121bca9,
/// src/Files.App/Views/MainPage.xaml, ViewModels/UserControls/SidebarViewModel.cs,
/// Utils/Storage/Search/FolderSearch.cs and Services/App/FileTagsService.cs.
@MainActor public final class TagMetadataQuery {
    public enum Failure: Error, Equatable, Sendable {
        case emptyRoots
        case invalidCandidateLimit
        case invalidGatheringDuration
        case emptyTagName
        case invalidRoot(URL)
        case nonlocalRoot(URL)
        case ubiquitousRoot(URL)
        case unavailableRootMetadata(URL)
        case alreadyUsed
        case startFailed
    }

    public enum Completion: Sendable, Equatable {
        case finishedGathering
        case candidateLimitReached
        case gatheringTimedOut
    }

    public enum SnapshotLimitError: Error, Equatable, Sendable {
        case invalidMaximumSnapshotEntries
    }

    public struct SnapshotExtent: Sendable, Equatable {
        public let availableRawCount: Int
        public let retainedCount: Int
        public var isTruncated: Bool { retainedCount < availableRawCount }
        /// Zero refers only to this captured snapshot, never to the filesystem.
        public var unretainedUniqueCandidateCount: Int? { isTruncated ? nil : 0 }
    }

    public enum Coverage: Sendable, Equatable {
        case indexedCandidates
        case partialIndexedCandidates
    }

    public enum Exclusion: Sendable, Hashable {
        case missingResultURL
        case invalidResultURL
        case outsideRoots
        case ubiquitousItem
        case nonlocalVolume
        case symbolicLink
        case unavailableMetadata
        case metadataReadFailed
    }

    public struct Result: Sendable, Equatable {
        /// Standardized, unresolved file URLs in ascending absolute-URL order, without duplicates.
        public let urls: [URL]
        /// Gathering termination, not a claim of complete filesystem coverage.
        public let completion: Completion
        /// Retained raw slots, including missing URLs. Other counts also describe only retained entries.
        public let snapshotResultCount: Int
        public let duplicateURLCount: Int
        /// Counts candidates admitted to the locality/tag metadata policy, including skips/errors.
        /// One slot can perform locality/path checks and, only when accepted, a tag-name read.
        public let candidateMetadataReadCount: Int
        /// Known candidates left uninspected in this snapshot. More may exist outside the snapshot.
        public let unreadSnapshotCandidateCount: Int
        public let exclusions: [Exclusion: Int]
        public let snapshotExtent: SnapshotExtent

        init(urls: [URL], completion: Completion, snapshotResultCount: Int,
             duplicateURLCount: Int, candidateMetadataReadCount: Int,
             unreadSnapshotCandidateCount: Int, exclusions: [Exclusion: Int],
             snapshotExtent: SnapshotExtent? = nil) {
            self.urls = urls
            self.completion = completion
            self.snapshotResultCount = snapshotResultCount
            self.duplicateURLCount = duplicateURLCount
            self.candidateMetadataReadCount = candidateMetadataReadCount
            self.unreadSnapshotCandidateCount = unreadSnapshotCandidateCount
            self.exclusions = exclusions
            self.snapshotExtent = snapshotExtent ?? SnapshotExtent(
                availableRawCount: snapshotResultCount, retainedCount: snapshotResultCount
            )
        }

        public var coverage: Coverage {
            completion != .finishedGathering || snapshotExtent.isTruncated || !exclusions.isEmpty
                ? .partialIndexedCandidates : .indexedCandidates
        }
    }

    private let request: TagMetadataRequest

    public init() {
        request = TagMetadataRequest(source: SpotlightTagCandidates(), policy: .native,
                                     gatheringDeadline: Self.armGatheringDeadline)
    }

    // The injected arm returns the task to cancel and can deliver expiry synchronously in tests.
    typealias GatheringDeadline = @MainActor (Duration, @escaping @MainActor () -> Void) -> Task<Void, Never>

    init(source: any TagMetadataCandidateSource, policy: TagMetadataReadPolicy,
         gatheringDeadline: @escaping GatheringDeadline = TagMetadataQuery.armGatheringDeadline) {
        request = TagMetadataRequest(source: source, policy: policy, gatheringDeadline: gatheringDeadline)
    }

    private static func armGatheringDeadline(after duration: Duration,
                                             expire: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        let deadline = ContinuousClock.now.advanced(by: duration)
        return Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return } // Cancellation disarms gathering expiry.
            guard !Task.isCancelled else { return }
            expire()
        }
    }

    /// The positive cap bounds candidate inspections, not gathering or snapshot size.
    /// Progress below the cap waits for initial gathering to finish; a snapshot at/above
    /// the cap ends gathering early and is partial. Tags match exactly, without trimming,
    /// case folding or wildcard interpretation. Other task cancellation is not inherited;
    /// cancel the returned task or this owner when its window operation is cancelled.
    /// The returned task retains request state, independently of this lifetime owner.
    public func start(namedTag: String, in directoryRoots: [URL], maximumCandidateReads: Int) throws -> Task<Result, any Error> {
        try request.start(namedTag: namedTag, in: directoryRoots,
                          maximumCandidateReads: maximumCandidateReads, maximumSnapshotEntries: nil, gatheringDuration: nil)
    }

    /// Bounds retained raw snapshot slots independently of candidate reads. Selection sorts
    /// only the retained native prefix; it does not select the globally first URLs.
    /// This bounds app-retained entry cardinality, not URL bytes, OS gathering, or call latency.
    public func start(namedTag: String, in directoryRoots: [URL], maximumCandidateReads: Int,
                      maximumSnapshotEntries: Int) throws -> Task<Result, any Error> {
        try request.start(namedTag: namedTag, in: directoryRoots,
                          maximumCandidateReads: maximumCandidateReads,
                          maximumSnapshotEntries: maximumSnapshotEntries, gatheringDuration: nil)
    }

    /// An opt-in response target for gathering only, starting after root validation and a
    /// successful source start. Main-actor work can delay expiry; metadata reads are not timed.
    public func start(namedTag: String, in directoryRoots: [URL], maximumCandidateReads: Int,
                      gatheringDuration: Duration?) throws -> Task<Result, any Error> {
        try request.start(namedTag: namedTag, in: directoryRoots,
                          maximumCandidateReads: maximumCandidateReads, maximumSnapshotEntries: nil,
                          gatheringDuration: gatheringDuration)
    }

    public func start(namedTag: String, in directoryRoots: [URL], maximumCandidateReads: Int,
                      maximumSnapshotEntries: Int, gatheringDuration: Duration?) throws -> Task<Result, any Error> {
        try request.start(namedTag: namedTag, in: directoryRoots,
                          maximumCandidateReads: maximumCandidateReads, maximumSnapshotEntries: maximumSnapshotEntries,
                          gatheringDuration: gatheringDuration)
    }

    public func cancel() { request.cancel() }

    // A caller testing cancellation can join the current OS metadata work after releasing its
    // injected boundary, without making cancellation wait for an uninterruptible OS call.
    var pendingMetadataWork: Task<Void, Never>? { request.worker }

    isolated deinit { request.cancel() }
}

@MainActor private final class TagMetadataRequest {
    typealias Failure = TagMetadataQuery.Failure
    typealias Result = TagMetadataQuery.Result
    typealias Completion = TagMetadataQuery.Completion
    typealias Exclusion = TagMetadataQuery.Exclusion

    private enum Phase: Equatable { case idle, validating, gathering, reading, finished }
    private var phase = Phase.idle
    private let source: any TagMetadataCandidateSource
    private let policy: TagMetadataReadPolicy
    private let cancellation = TagMetadataCancellation()
    private var sourceNeedsStop = false
    private var takingSnapshot = false
    private var finishedDuringSnapshot = false
    private var timedOutDuringSnapshot = false
    private let gatheringDeadline: TagMetadataQuery.GatheringDeadline
    private var deadlineTask: Task<Void, Never>?
    private var gatheringDuration: Duration?
    private(set) var worker: Task<Void, Never>?
    private var continuation: CheckedContinuation<Result, any Error>?
    private var roots: [URL] = []
    private var validatedRoots: [TagMetadataReadPolicy.Root] = []
    private var tagName = ""
    private var limit = 0
    private var snapshotLimit: Int?

    init(source: any TagMetadataCandidateSource, policy: TagMetadataReadPolicy,
         gatheringDeadline: @escaping TagMetadataQuery.GatheringDeadline) {
        self.source = source
        self.policy = policy
        self.gatheringDeadline = gatheringDeadline
    }

    func start(namedTag: String, in directoryRoots: [URL], maximumCandidateReads: Int,
               maximumSnapshotEntries: Int?, gatheringDuration: Duration?) throws -> Task<Result, any Error> {
        if cancellation.isCancelled { throw CancellationError() }
        guard phase == .idle else { throw Failure.alreadyUsed }
        guard !directoryRoots.isEmpty else { throw Failure.emptyRoots }
        guard maximumCandidateReads > 0 else { throw Failure.invalidCandidateLimit }
        if let maximumSnapshotEntries, maximumSnapshotEntries <= 0 {
            throw TagMetadataQuery.SnapshotLimitError.invalidMaximumSnapshotEntries
        }
        if let gatheringDuration, gatheringDuration <= .zero { throw Failure.invalidGatheringDuration }
        guard !namedTag.isEmpty else { throw Failure.emptyTagName }
        var normalizedRoots = Set<URL>()
        for root in directoryRoots {
            guard let url = Self.localFileURL(root, isDirectory: true) else { throw Failure.invalidRoot(root) }
            normalizedRoots.insert(url)
        }
        roots = normalizedRoots.sorted { $0.absoluteString < $1.absoluteString }
        tagName = namedTag
        limit = maximumCandidateReads
        snapshotLimit = maximumSnapshotEntries
        self.gatheringDuration = gatheringDuration
        phase = .validating
        return Task { try await waitForResult() }
    }

    private func waitForResult() async throws -> Result {
        try Task.checkCancellation()
        if cancellation.isCancelled { throw CancellationError() }
        let cancellation = cancellation
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let roots = roots, policy = policy
                worker = Task { [weak self] in
                    do {
                        var validatedRoots: [TagMetadataReadPolicy.Root] = []
                        for root in roots {
                            try cancellation.check()
                            validatedRoots.append(try await policy.validateRoot(root))
                        }
                        try cancellation.check()
                        self?.startGathering(validatedRoots: validatedRoots)
                    } catch {
                        self?.finish(.failure(error))
                    }
                }
            }
        } onCancel: { [weak self] in
            // Set this synchronously so a queued main-actor callback cannot win cancellation.
            cancellation.cancel()
            Task { @MainActor [weak self] in self?.cancel() }
        }
        try Task.checkCancellation()
        return result
    }

    func cancel() {
        cancellation.cancel()
        finish(.failure(CancellationError()))
    }

    private func startGathering(validatedRoots: [TagMetadataReadPolicy.Root]) {
        guard phase == .validating else { return }
        guard !cancellation.isCancelled else { cancel(); return }
        self.validatedRoots = validatedRoots
        phase = .gathering
        sourceNeedsStop = true
        if !source.start(in: roots, receive: { [weak self] event in self?.receive(event) }) {
            finish(.failure(Failure.startFailed))
            return
        }
        guard phase == .gathering, !cancellation.isCancelled, let gatheringDuration else { return }
        let task = gatheringDeadline(gatheringDuration) { [weak self] in self?.gatheringExpired() }
        if phase == .gathering { deadlineTask = task }
        else { task.cancel() }
    }

    private func cancelDeadline() {
        deadlineTask?.cancel()
        deadlineTask = nil
    }

    private func gatheringExpired() {
        guard phase == .gathering else { return }
        guard !cancellation.isCancelled else { cancel(); return }
        if takingSnapshot {
            timedOutDuringSnapshot = true
            return
        }
        phase = .reading
        cancelDeadline()
        // NSMetadataQuery.stop leaves available results readable. Keep the source/query
        // alive through capture, after removing observers and stopping further gathering.
        stopSource()
        guard phase == .reading, !cancellation.isCancelled else { cancel(); return }
        let cancellation = cancellation
        let snapshot = source.snapshot(maximumEntries: snapshotLimit, isCancelled: { cancellation.isCancelled })
        guard phase == .reading else { return }
        inspect(snapshot, finishedGathering: false, timedOut: true)
    }

    private func receive(_ event: TagMetadataQueryEvent) {
        guard phase == .gathering else { return }
        guard !cancellation.isCancelled else { cancel(); return }
        // Reenabling native updates can deliver a notification before snapshot() returns.
        if takingSnapshot {
            if event == .finishedGathering { finishedDuringSnapshot = true }
            return
        }
        let cancellation = cancellation
        takingSnapshot = true
        var snapshot = source.snapshot(maximumEntries: snapshotLimit, isCancelled: { cancellation.isCancelled })
        takingSnapshot = false
        guard phase == .gathering else { return }
        if timedOutDuringSnapshot {
            // Release the progress prefix before capturing the stopped query's final prefix.
            snapshot = TagMetadataSnapshot(entries: [], availableRawCount: 0)
            gatheringExpired()
            return
        }
        let finishedGathering = event == .finishedGathering || finishedDuringSnapshot
        if finishedDuringSnapshot && event != .finishedGathering && !cancellation.isCancelled {
            // The final batch may have arrived after the first snapshot's URL collection.
            snapshot = TagMetadataSnapshot(entries: [], availableRawCount: 0)
            takingSnapshot = true
            snapshot = source.snapshot(maximumEntries: snapshotLimit, isCancelled: { cancellation.isCancelled })
            takingSnapshot = false
        }
        finishedDuringSnapshot = false
        guard phase == .gathering else { return }
        if timedOutDuringSnapshot {
            snapshot = TagMetadataSnapshot(entries: [], availableRawCount: 0)
            gatheringExpired()
            return
        }
        inspect(snapshot, finishedGathering: finishedGathering, timedOut: false)
    }

    private func inspect(_ snapshot: TagMetadataSnapshot, finishedGathering: Bool, timedOut: Bool) {
        guard !cancellation.isCancelled else { cancel(); return }
        let cancellation = cancellation
        var exclusions: [Exclusion: Int] = [:]
        var candidates = Set<URL>()
        var duplicates = 0
        for value in snapshot.entries {
            guard !cancellation.isCancelled else { cancel(); return }
            guard let value else { exclusions[.missingResultURL, default: 0] += 1; continue }
            guard let normalized = Self.localFileURL(value) else {
                exclusions[.invalidResultURL, default: 0] += 1; continue
            }
            guard let url = logicalCandidate(normalized) else {
                exclusions[.outsideRoots, default: 0] += 1; continue
            }
            if !candidates.insert(url).inserted { duplicates += 1 }
        }
        guard timedOut || finishedGathering || candidates.count >= limit else { return }
        phase = .reading
        cancelDeadline()
        stopSource()
        guard phase == .reading, !cancellation.isCancelled else { cancel(); return }
        let ordered: [URL]
        do {
            ordered = try candidates.sorted {
                // Expiry cancels its own deadline task; sorting follows request cancellation.
                if cancellation.isCancelled { throw CancellationError() }
                return $0.absoluteString < $1.absoluteString
            }
        } catch { cancel(); return }
        let selected = Array(ordered.prefix(limit))
        let completion: Completion = timedOut ? .gatheringTimedOut
            : (finishedGathering && ordered.count <= limit ? .finishedGathering : .candidateLimitReached)
        let policy = policy, tagName = tagName, validatedRoots = validatedRoots
        let initialExclusions = exclusions
        let snapshotResultCount = snapshot.entries.count
        let uniqueCandidateCount = ordered.count
        let snapshotExtent = TagMetadataQuery.SnapshotExtent(
            availableRawCount: snapshot.availableRawCount, retainedCount: snapshotResultCount
        )
        worker = Task { [weak self] in
            do {
                var urls: [URL] = [], reads = 0
                var exclusions = initialExclusions
                for url in selected {
                    try cancellation.check()
                    // Reserve a cap slot before any resource read for the next candidate.
                    reads += 1
                    do {
                        let candidate = try await policy.candidate(url, in: validatedRoots,
                                                                   isCancelled: { cancellation.isCancelled })
                        try cancellation.check()
                        switch candidate {
                        case .tags(let names):
                            if names.contains(tagName) { urls.append(url) }
                        case .excluded(let reason):
                            exclusions[reason, default: 0] += 1
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        try cancellation.check()
                        exclusions[.metadataReadFailed, default: 0] += 1
                    }
                }
                try cancellation.check()
                self?.finish(.success(Result(
                    urls: urls, completion: completion, snapshotResultCount: snapshotResultCount,
                    duplicateURLCount: duplicates, candidateMetadataReadCount: reads,
                    unreadSnapshotCandidateCount: uniqueCandidateCount - reads, exclusions: exclusions,
                    snapshotExtent: snapshotExtent
                )))
            } catch {
                self?.finish(.failure(error))
            }
        }
    }

    private func finish(_ outcome: Swift.Result<Result, any Error>) {
        guard phase != .finished else { return }
        phase = .finished
        cancelDeadline()
        stopSource()
        worker?.cancel()
        worker = nil
        let pending = continuation
        continuation = nil
        if cancellation.isCancelled { pending?.resume(throwing: CancellationError()) }
        else { pending?.resume(with: outcome) }
    }

    private func stopSource() {
        guard sourceNeedsStop else { return }
        sourceNeedsStop = false
        source.stop()
    }

    private func logicalCandidate(_ url: URL) -> URL? {
        if roots.contains(where: { TagMetadataReadPolicy.contains(url, in: $0) }) { return url }
        // Spotlight can canonicalize aliases such as /var to /private/var. Map only
        // captured physical roots back to their selected spelling; policy still resolves
        // and checks the candidate again before any tag read.
        for root in validatedRoots where TagMetadataReadPolicy.contains(url, in: root.physicalURL) {
            return url.pathComponents.dropFirst(root.physicalURL.pathComponents.count)
                .reduce(root.logicalURL) { $0.appendingPathComponent($1, isDirectory: false) }
        }
        return nil
    }

    private static func localFileURL(_ url: URL, isDirectory: Bool = false) -> URL? {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.path.hasPrefix("/"),
              !url.path(percentEncoded: false).contains("\0") else { return nil }
        // An explicit directory hint avoids the initializer's implicit filesystem I/O.
        // URL.standardized removes dot segments without resolving filesystem symlinks.
        return URL(fileURLWithPath: url.path, isDirectory: isDirectory).standardized
    }

    isolated deinit {
        cancellation.cancel()
        deadlineTask?.cancel()
        worker?.cancel()
        if sourceNeedsStop { source.stop() }
        continuation?.resume(throwing: CancellationError())
    }
}

enum TagMetadataQueryEvent: Sendable, Equatable { case gatheringProgress, finishedGathering }

struct TagMetadataSnapshot: Sendable {
    let entries: [URL?]
    let availableRawCount: Int
}

@MainActor protocol TagMetadataCandidateSource: AnyObject {
    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool
    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot
    /// Stops gathering and removes all observers, including after a failed start.
    /// Available results must remain readable by snapshot() after stop().
    func stop()
}

private final class TagMetadataCancellation: Sendable {
    private let state = Mutex(false)
    var isCancelled: Bool { state.withLock { $0 } }
    func cancel() { state.withLock { $0 = true } }
    func check() throws {
        try Task.checkCancellation()
        if isCancelled { throw CancellationError() }
    }
}

// Public Foundation route, verified in NSMetadata.h / NSMetadataAttributes.h in MacOSX27.sdk:
// https://developer.apple.com/documentation/foundation/nsmetadataquery/searchscopes
// https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/iCloud/iCloud.html
@MainActor final class SpotlightTagCandidates: TagMetadataCandidateSource {
    private let query: NSMetadataQuery
    private let notifications: NotificationCenter
    private var observers: [any NSObjectProtocol] = []
    private var receive: (@MainActor (TagMetadataQueryEvent) -> Void)?
    private var active = false

    init(query: NSMetadataQuery = NSMetadataQuery(), notifications: NotificationCenter = .default) {
        self.query = query
        self.notifications = notifications
    }

    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool {
        precondition(!roots.isEmpty && !active)
        self.receive = receive
        active = true
        query.searchScopes = roots
        // A lone wildcard yields no local Spotlight results on current macOS.
        // Every indexed file has a nonempty public filesystem name.
        query.predicate = NSPredicate(format: "%K != %@", NSMetadataItemFSNameKey, "")
        query.operationQueue = .main
        let events: [(Notification.Name, TagMetadataQueryEvent)] = [
            (Notification.Name.NSMetadataQueryGatheringProgress, .gatheringProgress),
            (Notification.Name.NSMetadataQueryDidUpdate, .gatheringProgress),
            (Notification.Name.NSMetadataQueryDidFinishGathering, .finishedGathering)
        ]
        for (name, event) in events {
            // The query already delivers on operationQueue.main. Re-enqueueing here
            // can synchronously wait on the main thread during main-actor tests.
            observers.append(notifications.addObserver(forName: name, object: query, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.receive?(event) }
            })
        }
        return query.start()
    }

    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot {
        query.disableUpdates()
        defer { query.enableUpdates() }
        let availableRawCount = query.resultCount
        let retainedCount = min(availableRawCount, maximumEntries ?? availableRawCount)
        var urls: [URL?] = []
        for index in 0..<retainedCount {
            if isCancelled() { break }
            let item = query.result(at: index) as? NSMetadataItem
            if let url = item?.value(forAttribute: NSMetadataItemURLKey) as? URL {
                urls.append(url)
            } else if let path = item?.value(forAttribute: NSMetadataItemPathKey) as? String,
                      path.hasPrefix("/") {
                // Local Spotlight items expose their public path attribute even when
                // the URL attribute used by ubiquitous queries is absent.
                urls.append(URL(fileURLWithPath: path, isDirectory: false))
            } else {
                urls.append(nil)
            }
        }
        return TagMetadataSnapshot(entries: urls, availableRawCount: availableRawCount)
    }

    func stop() {
        guard active else { return }
        active = false
        receive = nil
        for observer in observers { notifications.removeObserver(observer) }
        observers.removeAll()
        query.stop()
    }

    isolated deinit {
        for observer in observers { notifications.removeObserver(observer) }
        if active { query.stop() }
    }
}
