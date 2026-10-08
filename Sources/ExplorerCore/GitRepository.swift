import Foundation

public struct GitChange: Sendable, Equatable {
    public let index: Character
    public let worktree: Character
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
    public func status(for url: URL) -> String {
        let path = url.resolvingSymlinksInPath().path
        if let change = changes[path] { return change.title }
        let children = changes.filter { $0.key.hasPrefix(path + "/") }.count
        return children > 0 ? "\(children) changes" : ""
    }
}

public actor GitRepository {
    public init() {}
    public func inspect(_ folder: URL) throws -> GitSnapshot? {
        var candidate = folder.resolvingSymlinksInPath()
        while !FileManager.default.fileExists(atPath: candidate.appendingPathComponent(".git").path) {
            guard candidate.path != "/" else { return nil }
            candidate = candidate.deletingLastPathComponent()
        }
        let root = URL(fileURLWithPath: try Self.run(["rev-parse", "--show-toplevel"], at: folder).trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath()
        let metadata = URL(fileURLWithPath: try Self.run(["rev-parse", "--absolute-git-dir"], at: root).trimmingCharacters(in: .whitespacesAndNewlines))
        var branch = try Self.run(["branch", "--show-current"], at: root).trimmingCharacters(in: .whitespacesAndNewlines)
        if branch.isEmpty { branch = "Detached · " + (try Self.run(["rev-parse", "--short", "HEAD"], at: root)).trimmingCharacters(in: .whitespacesAndNewlines) }
        let status = try Self.run(["status", "--porcelain=v1", "-z", "--untracked-files=normal"], at: root)
        let head = try Self.run(["rev-parse", "--verify", "--quiet", "HEAD"], at: root, expectedStatuses: [0, 1])
        let log = head.isEmpty ? nil : try Self.run(["log", "-1", "--format=%an%x00%s%x00%aI"], at: root)
        let parts = log?.split(separator: "\0", omittingEmptySubsequences: false).map(String.init) ?? []
        let date = parts.count == 3 ? ISO8601DateFormatter().date(from: parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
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
    private static func run(_ arguments: [String], at folder: URL, expectedStatuses: Set<Int32> = [0]) throws -> String {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", folder.path] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try Task.checkCancellation()
        let text = String(decoding: data, as: UTF8.self)
        guard expectedStatuses.contains(process.terminationStatus) else { throw NSError(domain: "Git", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: text.trimmingCharacters(in: .whitespacesAndNewlines)]) }
        return text
    }
}
