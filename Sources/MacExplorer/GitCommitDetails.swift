import Foundation
import ExplorerCore

// Files 37506839c60b405b5d6c4966052666842121bca9:
// DetailsLayoutPage.xaml:627-713,1054-1107; .xaml.cs:385-405,1321-1335;
// ShellViewModel.cs:2025-2031 (Files Community, MIT). Native viewport reads are bounded; commit headers remain unsortable.
@MainActor
final class GitCommitDetails {
    typealias Reader = @Sendable (URL, [URL], GitItemHistoryCachePolicy) async throws -> GitItemHistory?
    typealias Factory = @MainActor () -> GitCommitDetails
    static func make() -> GitCommitDetails {
        let repository = GitRepository()
        return GitCommitDetails(reader: { folder, items, policy in
            try await repository.itemHistory(in: folder, items: items, commitLimit: 128, cachePolicy: policy)
        })
    }

    struct Cell: Equatable {
        var text = ""
        var tooltip: String
    }
    private enum Outcome {
        case history(GitItemHistoryOutcome)
        case loading, unavailable, nonrepository, uninspected
    }
    private struct Batch: Equatable {
        let generation: UUID
        let paths: Set<Data>
    }
    static func key(_ url: URL) -> Data { Data(url.standardizedFileURL.path.utf8) }
    private let reader: Reader
    private let debounce: @MainActor () async throws -> Void
    private var generation: UUID?
    private var folder: URL?
    private var search = false
    private var fresh = true
    private var attempted: Batch?
    private var request = UUID()
    private var pendingNavigation = false
    private var stopped = false
    private(set) var repositoryAvailable: Bool?
    private var outcomes: [Data: Outcome] = [:]
    private var dateSnapshot = DateLabelRenderer().snapshot(format: .application, now: Date())
    private(set) var cells: [Data: [DetailsColumn: Cell]] = [:]
    private(set) var task: Task<Void, Never>?
    private var drainTask: Task<Void, Never>?
    var changed: (() -> Void)?
    private(set) var strings: [Data: [DetailsColumn: String]] = [:]

    func refreshPresentation(dateSnapshot: DateLabelSnapshot, notify: Bool = true) {
        self.dateSnapshot = dateSnapshot
        let previous = cells
        projectCells()
        if notify, cells != previous { changed?() }
    }

    private func projectCells() {
        cells = outcomes.mapValues { outcome in
            Dictionary(uniqueKeysWithValues: DetailsColumn.commitColumns.map { column in
                let cell: Cell
                switch outcome {
                case .history(.commit(let commit)):
                    switch column {
                    case .gitDateDetails:
                        let text = dateSnapshot.string(from: commit.authorDate)
                        cell = Cell(text: text, tooltip: text)
                    case .gitMessageDetails: cell = Cell(text: commit.subject, tooltip: commit.subject)
                    case .gitSHADetails: cell = Cell(text: commit.displaySHA, tooltip: commit.fullSHA)
                    default: cell = Cell(text: commit.authorName, tooltip: commit.authorName)
                    }
                case .history(.noCommit): cell = Cell(tooltip: "No commit found")
                case .history(.historyLimit):
                    cell = Cell(tooltip: column == .gitAuthorDetails ? "No author found within 128 commits" : "No commit found within 128 commits")
                case .loading:
                    cell = Cell(tooltip: column == .gitAuthorDetails ? "Loading last commit author" : "Loading last commit metadata")
                case .unavailable:
                    cell = Cell(tooltip: column == .gitAuthorDetails ? "Author unavailable. Use Refresh to retry." : "Commit metadata unavailable. Use Refresh to retry.")
                case .uninspected: cell = Cell(tooltip: "Not inspected; at most 64 visible items are read")
                case .nonrepository: cell = Cell(tooltip: "Not a Git repository")
                }
                return (column, cell)
            })
        }
        strings = cells.reduce(into: [:]) { result, pair in
            let text = pair.value.filter { !$0.value.text.isEmpty }.mapValues(\.text)
            if !text.isEmpty { result[pair.key] = text }
        }
    }
    var columnAvailable: Bool { repositoryAvailable != false }

    init(reader: @escaping Reader, debounce: @escaping @MainActor () async throws -> Void = {
        try await Task.sleep(for: .milliseconds(80))
    }) {
        self.reader = reader
        self.debounce = debounce
    }

    func accept(folder: URL?, search: Bool, generation: UUID) {
        let changedContext = self.generation != generation || self.folder.map(Self.key) != folder.map(Self.key) || self.search != search
        pendingNavigation = false
        stopped = false
        self.search = search
        if changedContext {
            cancel()
            self.generation = generation
            self.folder = folder
            fresh = true
            attempted = nil
            repositoryAvailable = nil
            outcomes = [:]
            cells = [:]
            strings = [:]
        }
    }

    func beginNavigation() { pendingNavigation = true; cancel() }
    func resumeAccepted() { pendingNavigation = false; stopped = false }
    func resumeSurface() { stopped = false }
    func stop() { stopped = true; cancel() }
    func cancel() {
        request = UUID()
        if task != nil { attempted = nil }
        if let pending = task {
            pending.cancel()
            let previous = drainTask
            drainTask = Task { await previous?.value; await pending.value }
        }
        task = nil
    }

    func shutdown() async {
        stop()
        await drainTask?.value
        drainTask = nil
    }

    func update(visibleURLs: [URL], eligible: Bool) {
        guard eligible, !search, !pendingNavigation, !stopped, let folder, let generation else { cancel(); return }
        guard repositoryAvailable != false else { return }
        let parent = Self.key(folder)
        var seen = Set<Data>()
        var urls: [URL] = []
        for url in visibleURLs {
            guard Self.key(url.deletingLastPathComponent()) == parent,
                  seen.insert(Self.key(url)).inserted else { continue }
            urls.append(url)
            if urls.count == 64 { break }
        }
        guard !urls.isEmpty else { cancel(); return }
        let batch = Batch(generation: generation, paths: Set(urls.map(Self.key)))
        // This precedes even warm preflight and also covers failed/nonrepository reads.
        guard attempted != batch else { return }
        cancel()
        attempted = batch
        let identity = request
        outcomes = Dictionary(uniqueKeysWithValues: urls.map { (Self.key($0), .loading) })
        projectCells()
        let reader = reader
        let debounce = debounce
        task = Task { [weak self] in
            do {
                try await debounce()
                try Task.checkCancellation()
                guard let policy = self?.beginRead(identity: identity) else { return }
                let result = try await reader(folder, urls, policy)
                try Task.checkCancellation()
                self?.deliver(result, identity: identity, batch: batch)
            } catch is CancellationError {
                self?.finishCancellation(identity: identity)
            } catch {
                self?.deliverError(identity: identity, batch: batch)
            }
        }
        changed?()
    }

    private func beginRead(identity: UUID) -> GitItemHistoryCachePolicy? {
        guard request == identity, !stopped, !pendingNavigation else { return nil }
        let policy: GitItemHistoryCachePolicy = fresh ? .reload : .reuseSnapshot
        fresh = false
        return policy
    }
    private func finishCancellation(identity: UUID) {
        guard request == identity else { return }
        task = nil
        attempted = nil
    }
    private func deliver(_ result: GitItemHistory?, identity: UUID, batch: Batch) {
        guard request == identity, generation == batch.generation, !stopped, !pendingNavigation else { return }
        repositoryAvailable = result != nil
        outcomes = Dictionary(uniqueKeysWithValues: batch.paths.map { ($0, result == nil ? .nonrepository : .uninspected) })
        for entry in result?.items ?? [] where batch.paths.contains(Self.key(entry.url)) {
            outcomes[Self.key(entry.url)] = .history(entry.outcome)
        }
        projectCells()
        task = nil
        changed?()
    }
    private func deliverError(identity: UUID, batch: Batch) {
        guard request == identity, generation == batch.generation, !stopped, !pendingNavigation else { return }
        outcomes = Dictionary(uniqueKeysWithValues: batch.paths.map { ($0, .unavailable) })
        projectCells()
        task = nil
        changed?()
    }
    func cell(for url: URL, column: DetailsColumn = .gitAuthorDetails) -> Cell {
        cells[Self.key(url)]?[column] ?? Cell(tooltip: "Not inspected; at most 64 visible items are read")
    }
    isolated deinit { task?.cancel() }
}
