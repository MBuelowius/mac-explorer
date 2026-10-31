import Foundation
import ExplorerCore

// Files 37506839c60b405b5d6c4966052666842121bca9:
// DetailsLayoutPage.xaml:673-678,1082-1097; .xaml.cs:385-405,1321-1335;
// ShellViewModel.cs:2025-2031 (Files Community, MIT). Native opt-in, unsortable adaptation.
@MainActor
final class GitAuthorDetails {
    typealias Reader = @Sendable (URL, [URL], GitItemHistoryCachePolicy) async throws -> GitItemHistory?
    typealias Factory = @MainActor () -> GitAuthorDetails
    static func make() -> GitAuthorDetails {
        let repository = GitRepository()
        return GitAuthorDetails(reader: { folder, items, policy in
            try await repository.itemHistory(in: folder, items: items, commitLimit: 128, cachePolicy: policy)
        })
    }

    struct Cell: Equatable {
        var text = ""
        var tooltip: String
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
    private(set) var cells: [Data: Cell] = [:]
    private(set) var task: Task<Void, Never>?
    private var drainTask: Task<Void, Never>?
    var changed: (() -> Void)?
    var strings: [Data: String] {
        cells.reduce(into: [:]) { result, pair in
            if !pair.value.text.isEmpty { result[pair.key] = pair.value.text }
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
            cells = [:]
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
        cells = Dictionary(uniqueKeysWithValues: urls.map { (Self.key($0), Cell(tooltip: "Loading last commit author")) })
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
        cells = [:]
        for entry in result?.items ?? [] where batch.paths.contains(Self.key(entry.url)) {
            let cell: Cell
            switch entry.outcome {
            case .commit(let commit): cell = Cell(text: commit.authorName, tooltip: commit.authorName)
            case .noCommit: cell = Cell(tooltip: "No commit found")
            case .historyLimit: cell = Cell(tooltip: "No author found within 128 commits")
            }
            cells[Self.key(entry.url)] = cell
        }
        task = nil
        changed?()
    }
    private func deliverError(identity: UUID, batch: Batch) {
        guard request == identity, generation == batch.generation, !stopped, !pendingNavigation else { return }
        cells = Dictionary(uniqueKeysWithValues: batch.paths.map { ($0, Cell(tooltip: "Author unavailable. Use Refresh to retry.")) })
        task = nil
        changed?()
    }
    func cell(for url: URL) -> Cell {
        cells[Self.key(url)] ?? Cell(tooltip: "Not inspected; at most 64 visible items are read")
    }
    isolated deinit { task?.cancel() }
}
