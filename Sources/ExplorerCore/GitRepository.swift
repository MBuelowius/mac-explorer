import Foundation

public struct GitItemStatus: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case clean, untracked, conflict, renamed, added, deleted, staged, modified
        case summary(Int)
    }

    public let kind: Kind
    public let title: String
    public static let clean = GitItemStatus(kind: .clean, title: "")
}

public struct GitChange: Sendable, Equatable {
    public let index: Character
    public let worktree: Character
    public var kind: GitItemStatus.Kind {
        if index == "?" { return .untracked }
        if index == "U" || worktree == "U" || ["AA", "DD"].contains(String([index, worktree])) { return .conflict }
        if index == "R" { return .renamed }
        if index == "A" { return .added }
        if index == "D" || worktree == "D" { return .deleted }
        return index != " " ? .staged : .modified
    }
    public var title: String {
        if index == "?" { return "Untracked" }
        if index == "U" || worktree == "U" || ["AA", "DD"].contains(String([index, worktree])) { return "Conflict" }
        if index == "R" { return worktree == " " ? "Renamed, staged" : "Renamed, modified" }
        if index == "A" { return worktree == " " ? "Added, staged" : "Added, modified" }
        if index == "D" || worktree == "D" { return "Deleted" }
        if index != " " { return worktree == " " ? "Staged" : "Staged, modified" }
        return "Modified"
    }
}

public struct GitSnapshot: Sendable {
    public let root: URL
    public let metadata: URL
    public let branch: String
    public let author: String?
    public let message: String?
    public let committed: Date?
    public let changes: [String: GitChange]
    public func itemStatus(for url: URL) -> GitItemStatus {
        let path = url.resolvingSymlinksInPath().path
        if let change = changes[path] { return GitItemStatus(kind: change.kind, title: change.title) }
        let children = changes.filter { $0.key.hasPrefix(path + "/") }.count
        return children > 0 ? GitItemStatus(kind: .summary(children), title: "\(children) changes") : .clean
    }
}

public actor GitRepository {
    private let makeProcess: @Sendable ([String]) -> any GitInspectionChild
    var itemHistoryCache: GitItemHistoryCacheEntry?
    var itemHistoryGeneration: UInt64 = 0

    public func invalidateItemHistoryCache() {
        itemHistoryGeneration &+= 1
        itemHistoryCache = nil
    }

    public init() { makeProcess = { GitInspectionProcess(arguments: $0) } }
    init(makeProcess: @escaping @Sendable ([String]) -> any GitInspectionChild) {
        self.makeProcess = makeProcess
    }

    public func inspect(_ folder: URL) async throws -> GitSnapshot? {
        try Task.checkCancellation()
        var candidate = folder.resolvingSymlinksInPath()
        while !FileManager.default.fileExists(atPath: candidate.appendingPathComponent(".git").path) {
            try Task.checkCancellation()
            guard candidate.path != "/" else { return nil }
            candidate = candidate.deletingLastPathComponent()
        }
        let root = URL(fileURLWithPath: try await run(["rev-parse", "--show-toplevel"], at: folder).trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath()
        let metadata = URL(fileURLWithPath: try await run(["rev-parse", "--absolute-git-dir"], at: root).trimmingCharacters(in: .whitespacesAndNewlines))
        var branch = try await run(["branch", "--show-current"], at: root).trimmingCharacters(in: .whitespacesAndNewlines)
        if branch.isEmpty { branch = "Detached · " + (try await run(["rev-parse", "--short", "HEAD"], at: root)).trimmingCharacters(in: .whitespacesAndNewlines) }
        let status = try await run(["status", "--porcelain=v1", "-z", "--untracked-files=normal"], at: root)
        let head = try await run(["rev-parse", "--verify", "--quiet", "HEAD"], at: root, expectedStatuses: [0, 1])
        let log = head.isEmpty ? nil : try await run(["log", "-1", "--format=%an%x00%s%x00%aI"], at: root)
        let parts = log?.split(separator: "\0", omittingEmptySubsequences: false).map(String.init) ?? []
        let date = parts.count == 3 ? ISO8601DateFormatter().date(from: parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
        try Task.checkCancellation()
        return GitSnapshot(root: root, metadata: metadata, branch: branch, author: parts.count == 3 ? parts[0] : nil, message: parts.count == 3 ? parts[1] : nil, committed: date, changes: Self.parseStatus(status, root: root))
    }
    static func parseStatus(_ text: String, root: URL) -> [String: GitChange] {
        let records = text.split(separator: "\0", omittingEmptySubsequences: true)
        var changes: [String: GitChange] = [:]
        var index = 0
        while index < records.count {
            let record = Array(records[index])
            index += 1
            guard record.count >= 4 else { continue }
            let path = String(record.dropFirst(3))
            changes[root.appendingPathComponent(path).path] = GitChange(index: record[0], worktree: record[1])
            if record[0] == "R" || record[0] == "C" { index += 1 }
        }
        return changes
    }
    private func run(_ arguments: [String], at folder: URL, expectedStatuses: Set<Int32> = [0]) async throws -> String {
        let output = try await runOutput(arguments, at: folder, expectedStatuses: expectedStatuses)
        return String(decoding: output.data, as: UTF8.self)
    }

    func runOutput(_ arguments: [String], at folder: URL, globalOptions: [String] = [], expectedStatuses: Set<Int32> = [0]) async throws -> GitInspectionOutput {
        try Task.checkCancellation()
        let process = makeProcess(["--no-optional-locks", "-c", "core.fsmonitor=false"] + globalOptions + ["-C", folder.path] + arguments)
        let output = try await GitInspectionCommand(process: process).output()
        let text = String(decoding: output.data, as: UTF8.self)
        try Task.checkCancellation()
        guard expectedStatuses.contains(output.status) else { throw NSError(domain: "Git", code: Int(output.status), userInfo: [NSLocalizedDescriptionKey: text.trimmingCharacters(in: .whitespacesAndNewlines)]) }
        return output
    }
}

struct GitInspectionOutput: Sendable {
    let data: Data
    let status: Int32
}

// Launch/collection have one worker owner; only termination may run concurrently.
// A successful launch must be collected and reaped, including on a read error.
protocol GitInspectionChild: AnyObject, Sendable {
    func launch() throws
    func collect() throws -> GitInspectionOutput
    func terminate()
}

final class GitInspectionProcess: GitInspectionChild, @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()

    init(arguments: [String], executableURL: URL = URL(fileURLWithPath: "/usr/bin/git"), standardInput: Pipe? = nil) {
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        if let standardInput { process.standardInput = standardInput }
    }

    func launch() throws { try process.run() }

    func collect() throws -> GitInspectionOutput {
        let data: Data
        do {
            data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        } catch {
            // A failed reader cannot drain more output; stop the owned writer before reaping.
            terminate()
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        return GitInspectionOutput(data: data, status: process.terminationStatus)
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

final class GitInspectionCommand: @unchecked Sendable {
    private enum Phase { case pending, launching, running, finished }
    private let lock = NSLock()
    private let process: any GitInspectionChild
    private var phase = Phase.pending
    private var cancelled = false

    init(process: any GitInspectionChild) { self.process = process }

    func output() async throws -> GitInspectionOutput {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: Result<GitInspectionOutput, any Error> = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: Result { try self.execute() })
                }
            }
            // Cancellation also takes precedence over launch/read errors delivered by the worker.
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            self.cancel()
        }
    }

    private func execute() throws -> GitInspectionOutput {
        try lock.withLock {
            if cancelled { throw CancellationError() }
            phase = .launching
        }
        defer { lock.withLock { phase = .finished } }
        try process.launch()
        lock.withLock {
            phase = .running
            // A cancellation during run() cannot terminate an unlaunched Process.
            if cancelled { process.terminate() }
        }
        return try process.collect()
    }

    private func cancel() {
        lock.withLock {
            guard phase != .finished else { return }
            cancelled = true
            // Keep completion and termination ordered for this exact Process instance.
            if phase == .running { process.terminate() }
        }
    }
}
