import Foundation
import Darwin

public struct GitItemCommit: Sendable, Equatable {
    public let fullSHA: String
    public var displaySHA: String { String(fullSHA.prefix(7)) }
    public let authorName: String
    public let authorDate: Date
    public let subject: String
}

public enum GitItemHistoryOutcome: Sendable, Equatable {
    case commit(GitItemCommit)
    case noCommit
    case historyLimit
}

public struct GitItemHistoryEntry: Sendable, Equatable {
    public let url: URL
    public let outcome: GitItemHistoryOutcome
}

public struct GitItemHistory: Sendable {
    public let root: URL
    public let capturedHEAD: String?
    public let examinedCommitCount: Int
    public let items: [GitItemHistoryEntry]
}

public enum GitItemHistoryError: Error, Sendable {
    case invalidRequest
    case nonlocalOrUbiquitousLocation
    case malformedOutput
    case unavailableHistory
}

public enum GitItemHistoryCachePolicy: Sendable {
    case reload
    case reuseSnapshot
}

struct GitItemHistoryCacheEntry: Sendable {
    let root: URL
    let head: String
    let commitLimit: Int
    let relativePathBytes: Set<Data>
    let outcomes: [Data: GitItemHistoryOutcome]
    let examinedCommitCount: Int
}

extension GitRepository {
    /// Only lexical direct children from an ordinary folder listing are accepted.
    /// Empty requests throw; nonrepositories return nil; unborn repositories return noCommit.
    /// The UTF-8 path argument budget is 65,536 bytes, including duplicates and NUL separators.
    /// At most 3 * commitLimit + 4 commands, independent of item count (maximum 64).
    /// Git's default reverse commit-time traversal can differ from LibGit2 at timestamp ties.
    /// This metadata preflight is not provider detection or object/config filesystem isolation:
    /// worktree metadata and alternates can point outside the requested folder.
    /// Always reloads history, bypassing any previously cached snapshot.
    public func itemHistory(in folder: URL, items: [URL], commitLimit: Int = 128) async throws -> GitItemHistory? {
        try await itemHistory(in: folder, items: items, commitLimit: commitLimit,
                              cachePolicy: .reload, isUbiquitous: Self.recognizedUbiquitous)
    }

    /// Reuses a successful bounded metadata snapshot only after fresh validation, root and HEAD reads.
    /// Root, nonoptional HEAD, limit and the exact normalized relative path set must match.
    /// Matching HEAD does not prove unchanged shallow boundaries, grafts, replacement refs,
    /// config or older object availability. Outcomes (including noCommit/historyLimit) and
    /// examinedCommitCount describe the original read. URLs and order come from this request.
    /// Reload clears the snapshot immediately and propagates fresh errors without stale fallback.
    public func itemHistory(in folder: URL, items: [URL], commitLimit: Int = 128,
                            cachePolicy: GitItemHistoryCachePolicy) async throws -> GitItemHistory? {
        try await itemHistory(in: folder, items: items, commitLimit: commitLimit,
                              cachePolicy: cachePolicy, isUbiquitous: Self.recognizedUbiquitous)
    }

    func itemHistory(in folder: URL, items: [URL], commitLimit: Int,
                     cachePolicy: GitItemHistoryCachePolicy = .reload,
                     isUbiquitous: @Sendable (URL) throws -> Bool) async throws -> GitItemHistory? {
        itemHistoryGeneration &+= 1
        let generation = itemHistoryGeneration
        if case .reload = cachePolicy { itemHistoryCache = nil }
        try Task.checkCancellation()
        guard (1...256).contains(commitLimit), !items.isEmpty, items.count <= 64,
              Self.localFileURL(folder) else { throw GitItemHistoryError.invalidRequest }
        let lexicalFolder = folder.standardizedFileURL
        let lexicalFolderBytes = Data(lexicalFolder.path.utf8)
        var children: [(url: URL, name: String)] = []
        var seen = Set<Data>()
        var argumentBytes = 0
        for item in items {
            guard Self.localFileURL(item) else { throw GitItemHistoryError.invalidRequest }
            // Standardization can shorten an overlong URL; budget the supplied path first.
            argumentBytes += item.path(percentEncoded: false).utf8.count + 1
            guard argumentBytes <= 65_536 else { throw GitItemHistoryError.invalidRequest }
            let child = item.standardizedFileURL
            let childBytes = Data(child.path.utf8)
            guard childBytes != lexicalFolderBytes,
                  Data(child.deletingLastPathComponent().path.utf8) == lexicalFolderBytes else {
                throw GitItemHistoryError.invalidRequest
            }
            if seen.insert(childBytes).inserted { children.append((item, child.lastPathComponent)) }
        }
        let resolvedFolder = lexicalFolder.resolvingSymlinksInPath()
        guard children.reduce(0, { $0 + resolvedFolder.appendingPathComponent($1.name).path.utf8.count + 1 }) <= 65_536 else {
            throw GitItemHistoryError.invalidRequest
        }
        let values = try resolvedFolder.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey])
        guard values.isDirectory == true, values.volumeIsLocal == true else {
            throw GitItemHistoryError.nonlocalOrUbiquitousLocation
        }
        // Check both lexical and resolved ancestry; never resolve a leaf item's symlink.
        var candidate: URL? = nil
        for start in [lexicalFolder, resolvedFolder] {
            var ancestor = start
            while true {
                try Task.checkCancellation()
                if try isUbiquitous(ancestor) { throw GitItemHistoryError.nonlocalOrUbiquitousLocation }
                let marker = ancestor.appendingPathComponent(".git")
                if FileManager.default.fileExists(atPath: marker.path) {
                    if try isUbiquitous(marker) { throw GitItemHistoryError.nonlocalOrUbiquitousLocation }
                    if start == resolvedFolder, candidate == nil { candidate = ancestor }
                }
                if ancestor.path == "/" { break }
                ancestor = ancestor.deletingLastPathComponent()
            }
        }
        guard candidate != nil else { return nil }
        let rootText = try await historyText(["rev-parse", "--show-toplevel"], at: resolvedFolder)
        guard rootText.hasSuffix("\n") else { throw GitItemHistoryError.malformedOutput }
        let rootPath = String(rootText.dropLast())
        guard rootPath.hasPrefix("/"), !rootPath.contains("\0") else { throw GitItemHistoryError.malformedOutput }
        let root = URL(fileURLWithPath: rootPath).standardizedFileURL
        let prefix = root.path == "/" ? "/" : root.path + "/"
        guard resolvedFolder.path == root.path || resolvedFolder.path.hasPrefix(prefix) else {
            throw GitItemHistoryError.malformedOutput
        }
        let relativeFolder = resolvedFolder.path == root.path ? "" : String(resolvedFolder.path.dropFirst(prefix.count)) + "/"
        let paths = children.map { relativeFolder + $0.name }
        let pathBytes = paths.map { Data($0.utf8) }
        let headOutput = try await runOutput(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], at: root,
                                             globalOptions: Self.historyOptions, expectedStatuses: [0, 1])
        if headOutput.status == 1 {
            guard headOutput.data.isEmpty else { throw GitItemHistoryError.malformedOutput }
            let symbolic = try await runOutput(["symbolic-ref", "--quiet", "HEAD"], at: root,
                                               globalOptions: Self.historyOptions, expectedStatuses: [0, 1])
            guard symbolic.status == 0 else { throw GitItemHistoryError.unavailableHistory }
            let referenceText = try Self.historyUTF8(symbolic.data)
            guard referenceText.hasSuffix("\n") else { throw GitItemHistoryError.malformedOutput }
            let reference = String(referenceText.dropLast())
            guard reference.hasPrefix("refs/heads/"), reference.count > "refs/heads/".count,
                  !reference.contains("\0"), !reference.contains("\n"), !reference.contains("\r") else {
                throw GitItemHistoryError.unavailableHistory
            }
            let target = try await runOutput(["show-ref", "--verify", "--quiet", "--", reference], at: root,
                                             globalOptions: Self.historyOptions, expectedStatuses: [0, 1])
            // A failed object lookup is unborn only when the symbolic branch itself is absent.
            guard target.status == 1, target.data.isEmpty else { throw GitItemHistoryError.unavailableHistory }
            return GitItemHistory(root: root, capturedHEAD: nil, examinedCommitCount: 0,
                                  items: children.map { GitItemHistoryEntry(url: $0.url, outcome: .noCommit) })
        }
        let headText = try Self.historyUTF8(headOutput.data)
        guard headText.hasSuffix("\n") else { throw GitItemHistoryError.malformedOutput }
        let head = String(headText.dropLast())
        guard Self.historyOID(head) else { throw GitItemHistoryError.malformedOutput }
        let relativePathBytes = Set(pathBytes)
        if case .reuseSnapshot = cachePolicy, generation == itemHistoryGeneration,
           let snapshot = itemHistoryCache, snapshot.root == root, snapshot.head == head,
           snapshot.commitLimit == commitLimit, snapshot.relativePathBytes == relativePathBytes {
            let result = GitItemHistory(root: root, capturedHEAD: head, examinedCommitCount: snapshot.examinedCommitCount,
                                        items: children.indices.map {
                                            GitItemHistoryEntry(url: children[$0].url, outcome: snapshot.outcomes[pathBytes[$0]]!)
                                        })
            try Task.checkCancellation()
            return result
        }
        let configuration = try await runOutput(["config", "--type=bool", "--get", "core.precomposeUnicode"], at: root,
                                                globalOptions: Self.historyOptions, expectedStatuses: [0, 1])
        let precompose: Bool
        if configuration.status == 1 {
            guard configuration.data.isEmpty else { throw GitItemHistoryError.malformedOutput }
            precompose = false
        } else if configuration.data == Data("true\n".utf8) {
            precompose = true
        } else if configuration.data == Data("false\n".utf8) {
            precompose = false
        } else {
            throw GitItemHistoryError.malformedOutput
        }
        let gitPathBytes = try pathBytes.map { precompose ? try Self.historyPrecomposedPath($0) : $0 }
        guard gitPathBytes.reduce(0, { $0 + $1.count + 1 }) <= 65_536 else {
            throw GitItemHistoryError.invalidRequest
        }
        let gitPaths = try gitPathBytes.map(Self.historyUTF8)
        let revisionText = try await historyText(["rev-list", "--parents", "--max-count=\(commitLimit + 1)", head], at: root)
        let revisions = try Self.historyRevisions(revisionText, head: head, maximum: commitLimit + 1)
        var outcomes: [GitItemHistoryOutcome?] = Array(repeating: nil, count: children.count)
        var examined = 0
        // Cache one OID's batch; the usual linear walk reuses the previous parent read.
        var cachedTree: (oid: String, paths: Set<Data>, entries: [Data: String])?
        for revision in revisions.prefix(commitLimit) {
            try Task.checkCancellation()
            let unresolved = paths.indices.filter { outcomes[$0] == nil }
            if unresolved.isEmpty { break }
            examined += 1
            let requested = unresolved.map { gitPaths[$0] }
            let current: [Data: String]
            if let cachedTree, cachedTree.oid == revision.oid,
               Set(unresolved.map { gitPathBytes[$0] }).isSubset(of: cachedTree.paths) {
                current = cachedTree.entries
            } else {
                current = try await historyTree(revision.oid, paths: requested, at: root)
            }
            for index in unresolved where current[gitPathBytes[index]] == nil { outcomes[index] = .noCommit }
            let present = unresolved.filter { outcomes[$0] == nil }
            var changed: [Int] = []
            if revision.parents.isEmpty { changed = present }
            else if revision.parents.count == 1, !present.isEmpty {
                // The lookahead record is not traversed; an in-cap commit still needs its parent comparison.
                let parentPaths = present.map { gitPaths[$0] }
                let parent = try await historyTree(revision.parents[0], paths: parentPaths, at: root)
                cachedTree = (revision.parents[0], Set(present.map { gitPathBytes[$0] }), parent)
                // Target OIDs only: a leaf mode-only change is intentionally ignored.
                changed = present.filter { current[gitPathBytes[$0]] != parent[gitPathBytes[$0]] }
            }
            if !changed.isEmpty {
                let metadata = try await historyCommit(revision.oid, at: root)
                for index in changed { outcomes[index] = .commit(metadata) }
            }
        }
        let remainder: GitItemHistoryOutcome = revisions.count > commitLimit ? .historyLimit : .noCommit
        let entries = children.indices.map { GitItemHistoryEntry(url: children[$0].url, outcome: outcomes[$0] ?? remainder) }
        let snapshot = GitItemHistoryCacheEntry(root: root, head: head, commitLimit: commitLimit,
                                               relativePathBytes: relativePathBytes,
                                               outcomes: Dictionary(uniqueKeysWithValues: paths.indices.map { (pathBytes[$0], entries[$0].outcome) }),
                                               examinedCommitCount: examined)
        try Task.checkCancellation()
        if generation == itemHistoryGeneration { itemHistoryCache = snapshot }
        return GitItemHistory(root: root, capturedHEAD: head, examinedCommitCount: examined, items: entries)
    }

    private static let historyOptions = ["--no-lazy-fetch", "--literal-pathspecs"]

    private static func historyPrecomposedPath(_ path: Data) throws -> Data {
        // UTF-8-MAC preserves exclusions such as OHM SIGN that generic NFC would replace.
        guard let converter = iconv_open("UTF-8", "UTF-8-MAC"),
              converter != OpaquePointer(bitPattern: -1) else {
            throw GitItemHistoryError.unavailableHistory
        }
        defer { iconv_close(converter) }
        var input = path.map { CChar(bitPattern: $0) }
        var output = [CChar](repeating: 0, count: 65_536)
        var inputRemaining = input.count
        var outputRemaining = output.count
        try input.withUnsafeMutableBufferPointer { source in
            try output.withUnsafeMutableBufferPointer { destination in
                var sourcePointer = source.baseAddress
                var destinationPointer = destination.baseAddress
                let converted = iconv(converter, &sourcePointer, &inputRemaining, &destinationPointer, &outputRemaining)
                guard converted == 0, inputRemaining == 0 else {
                    if converted == ~0, errno == E2BIG { throw GitItemHistoryError.invalidRequest }
                    throw GitItemHistoryError.unavailableHistory
                }
                guard iconv(converter, nil, nil, &destinationPointer, &outputRemaining) == 0 else {
                    if errno == E2BIG { throw GitItemHistoryError.invalidRequest }
                    throw GitItemHistoryError.unavailableHistory
                }
            }
        }
        return Data(output.prefix(output.count - outputRemaining).map { UInt8(bitPattern: $0) })
    }

    private static func localFileURL(_ url: URL) -> Bool {
        url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost") &&
        url.path.hasPrefix("/") && !url.path(percentEncoded: false).contains("\0") && url.query == nil && url.fragment == nil &&
        url.user == nil && url.password == nil && url.port == nil
    }

    private static func recognizedUbiquitous(_ url: URL) throws -> Bool {
        if FileManager.default.isUbiquitousItem(at: url) { return true }
        return try url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem == true
    }

    private func historyText(_ arguments: [String], at root: URL) async throws -> String {
        let output = try await runOutput(arguments, at: root, globalOptions: Self.historyOptions)
        return try Self.historyUTF8(output.data)
    }

    private static func historyUTF8(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw GitItemHistoryError.malformedOutput }
        return text
    }

    private static func historyOID(_ text: String) -> Bool {
        (text.utf8.count == 40 || text.utf8.count == 64) &&
        text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } && text.contains(where: { $0 != "0" })
    }

    private static func historyRevisions(_ text: String, head: String, maximum: Int) throws -> [(oid: String, parents: [String])] {
        guard text.hasSuffix("\n") else { throw GitItemHistoryError.malformedOutput }
        let lines = text.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
        guard !lines.isEmpty, lines.count <= maximum else { throw GitItemHistoryError.malformedOutput }
        var seen = Set<String>()
        let revisions = try lines.map { line in
            let fields = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            guard let oid = fields.first, fields.allSatisfy({ historyOID($0) && $0.count == head.count }),
                  seen.insert(oid).inserted else { throw GitItemHistoryError.malformedOutput }
            return (oid: oid, parents: Array(fields.dropFirst()))
        }
        guard revisions.first?.oid == head else { throw GitItemHistoryError.malformedOutput }
        return revisions
    }

    private func historyTree(_ oid: String, paths: [String], at root: URL) async throws -> [Data: String] {
        var seen = Set<Data>()
        let arguments = paths.filter { seen.insert(Data($0.utf8)).inserted }
        let text = try await historyText(["ls-tree", "-z", "--full-tree", oid, "--"] + arguments, at: root)
        if text.isEmpty { return [:] }
        guard text.hasSuffix("\0") else { throw GitItemHistoryError.malformedOutput }
        let requested = Set(paths.map { Data($0.utf8) })
        var entries: [Data: String] = [:]
        // Split NUL records first; a filename can contain tabs and newlines.
        for record in text.dropLast().split(separator: "\0", omittingEmptySubsequences: false) {
            guard let tab = record.firstIndex(of: "\t") else { throw GitItemHistoryError.malformedOutput }
            let header = record[..<tab].split(separator: " ", omittingEmptySubsequences: false)
            let path = Data(record[record.index(after: tab)...].utf8)
            guard header.count == 3, ["100644", "100755", "120000", "040000", "160000"].contains(String(header[0])),
                  (header[0] == "040000" ? header[1] == "tree" : header[0] == "160000" ? header[1] == "commit" : header[1] == "blob"),
                  Self.historyOID(String(header[2])), header[2].count == oid.count,
                  requested.contains(path), entries[path] == nil else { throw GitItemHistoryError.malformedOutput }
            entries[path] = String(header[2])
        }
        return entries
    }

    private func historyCommit(_ oid: String, at root: URL) async throws -> GitItemCommit {
        let text = try await historyText(["show", "-s", "--no-show-signature", "--no-mailmap", "--no-notes", "--encoding=UTF-8",
                                          "--format=format:%H%x00%an%x00%aI%x00%s%x00", oid, "--"], at: root)
        let fields = text.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5, fields[4].isEmpty, fields[0] == oid,
              fields[2].range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) != nil,
              let date = ISO8601DateFormatter().date(from: fields[2]) else { throw GitItemHistoryError.malformedOutput }
        return GitItemCommit(fullSHA: oid, authorName: fields[1], authorDate: date, subject: fields[3])
    }
}
