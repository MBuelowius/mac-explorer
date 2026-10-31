import Foundation
import Testing
@testable import ExplorerCore

private let historyA = String(repeating: "a", count: 40)
private let historyB = String(repeating: "b", count: 40)
private let historyC = String(repeating: "c", count: 40)
private let historyD = String(repeating: "d", count: 40)
private let historyX = String(repeating: "1", count: 40)
private let historyY = String(repeating: "2", count: 40)

@Test func itemHistoryBatchesDistinctCommitsPinsHeadAndDistinguishesCap() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let names = ["a", "日本語\n:name*.txt", "mode", "missing"]
    let first = tree("a", historyX) + tree(names[1], historyX) + tree("mode", historyX, mode: "100755")
    let parent = tree("a", historyY) + tree(names[1], historyX) + tree("mode", historyX)
    let older = tree(names[1], historyY) + tree("mode", historyX)
    let script = HistoryTranscript(folder.root, frames: [
        .init(["rev-parse", "--show-toplevel"], folder.root.path + "\n"),
        .init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], historyA + "\n"),
        .init(["rev-list", "--parents", "--max-count=3", historyA], "\(historyA) \(historyB)\n\(historyB) \(historyC)\n\(historyC) \(historyD)\n"),
        .init(["ls-tree", "-z", "--full-tree", historyA, "--"] + names, first),
        .init(["ls-tree", "-z", "--full-tree", historyB, "--"] + Array(names.prefix(3)), parent),
        metadataFrame(historyA, "First author", "First subject"),
        .init(["ls-tree", "-z", "--full-tree", historyC, "--", names[1], "mode"], older),
        metadataFrame(historyB, "Older author", "Older subject")
    ])
    let urls = names.map { folder.root.appendingPathComponent($0) }
    let result = try #require(await GitRepository(makeProcess: script.make).itemHistory(in: folder.root, items: urls + [urls[0]], commitLimit: 2))
    #expect(result.root == folder.root)
    #expect(result.capturedHEAD == historyA)
    #expect(result.examinedCommitCount == 2)
    #expect(result.items.map(\.url) == urls)
    #expect(commit(result.items[0].outcome)?.fullSHA == historyA)
    #expect(commit(result.items[1].outcome)?.authorName == "Older author")
    #expect(commit(result.items[1].outcome)?.displaySHA == "bbbbbbb")
    #expect(result.items[2].outcome == .historyLimit)
    #expect(result.items[3].outcome == .noCommit)
    #expect(script.calls.count == 8)
    // Every post-capture revision argument is an OID; no second HEAD lookup can mix a moved branch.
    script.expectComplete()
}

@Test func itemHistorySkipsMergesButMissingAtMergeHasNoCommit() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let script = HistoryTranscript(folder.root, frames: startup(folder.root, revisions:
        "\(historyA) \(historyB) \(historyC)\n\(historyB)\n", limit: 128) + [
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", "present", "missing"], tree("present", historyX)),
        .init(["ls-tree", "-z", "--full-tree", historyB, "--", "present"], tree("present", historyY)),
        metadataFrame(historyB, "Root author", "Root subject")
    ])
    let result = try #require(await GitRepository(makeProcess: script.make).itemHistory(in: folder.root, items: ["present", "missing"].map { folder.root.appendingPathComponent($0) }))
    #expect(result.examinedCommitCount == 2)
    #expect(commit(result.items[0].outcome)?.fullSHA == historyB)
    #expect(result.items[1].outcome == .noCommit)
    script.expectComplete()
}

@Test func itemHistoryExhaustedMergeIsNoCommitRatherThanLimit() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let script = HistoryTranscript(folder.root, frames: startup(folder.root, revisions: "\(historyA) \(historyB) \(historyC)\n", limit: 1) + [
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", "file"], tree("file", historyX))
    ])
    let result = try #require(await GitRepository(makeProcess: script.make).itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")], commitLimit: 1))
    #expect(result.items[0].outcome == .noCommit)
    script.expectComplete()
}

@Test func itemHistoryRejectsInvalidRequestsAndRecognizedUbiquityBeforeGit() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let script = HistoryTranscript(folder.root, frames: [])
    let repository = GitRepository(makeProcess: script.make)
    let child = folder.root.appendingPathComponent("child")
    let invalid: [(URL, [URL], Int)] = [
        (folder.root, [], 128), (folder.root, [child], 0), (folder.root, [child], 257),
        (folder.root, Array(repeating: child, count: 65), 1),
        (folder.root, [folder.root], 1), (folder.root, [folder.root.deletingLastPathComponent().appendingPathComponent("sibling")], 1),
        (folder.root, [child.appendingPathComponent("nested")], 1),
        (folder.root, [URL(string: "file://server/tmp/child")!], 1),
        (URL(string: "https://example.com/folder")!, [child], 1),
        (folder.root, [folder.root.appendingPathComponent("bad\0name")], 1),
        (folder.root, [URL(string: folder.root.absoluteString + "/bad%00name")!], 1),
        (folder.root, [folder.root.appendingPathComponent(String(repeating: "x", count: 65_537))], 1)
    ]
    for (root, items, limit) in invalid {
        await #expect(throws: GitItemHistoryError.self) { try await repository.itemHistory(in: root, items: items, commitLimit: limit) }
    }
    for rejected in [folder.root, folder.root.deletingLastPathComponent(), folder.root.appendingPathComponent(".git")] {
        await #expect(throws: GitItemHistoryError.self) {
            try await repository.itemHistory(in: folder.root, items: [child], commitLimit: 1, isUbiquitous: { $0 == rejected })
        }
    }
    #expect(script.calls.isEmpty)
}

@Test func itemHistoryNonrepositoryAndUnbornAreExplicit() async throws {
    let folder = try HistoryFolder(marker: false)
    defer { folder.cleanup() }
    let empty = HistoryTranscript(folder.root, frames: [])
    #expect(try await GitRepository(makeProcess: empty.make).itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")]) == nil)
    #expect(empty.calls.isEmpty)
    try FileManager.default.createDirectory(at: folder.root.appendingPathComponent(".git"), withIntermediateDirectories: false)
    let script = HistoryTranscript(folder.root, frames: [
        .init(["rev-parse", "--show-toplevel"], folder.root.path + "\n"),
        .init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], "", status: 1),
        .init(["symbolic-ref", "--quiet", "HEAD"], "refs/heads/main\n"),
        .init(["show-ref", "--verify", "--quiet", "--", "refs/heads/main"], "", status: 1)
    ])
    let result = try #require(await GitRepository(makeProcess: script.make).itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")]))
    #expect(result.capturedHEAD == nil)
    #expect(result.examinedCommitCount == 0)
    #expect(result.items[0].outcome == .noCommit)
    script.expectComplete()
}

@Test func itemHistoryUnresolvableHeadDoesNotBecomeUnborn() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let start: [HistoryFrame] = [
        .init(["rev-parse", "--show-toplevel"], folder.root.path + "\n"),
        .init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], "", status: 1)
    ]
    let endings: [[HistoryFrame]] = [
        [.init(["symbolic-ref", "--quiet", "HEAD"], "", status: 1)],
        [.init(["symbolic-ref", "--quiet", "HEAD"], "refs/heads/main\n"),
         .init(["show-ref", "--verify", "--quiet", "--", "refs/heads/main"], historyA + "\n")],
        [.init(["symbolic-ref", "--quiet", "HEAD"], "refs/heads/main\n"),
         .init(["show-ref", "--verify", "--quiet", "--", "refs/heads/main"], "bad ref", status: 128)]
    ]
    for ending in endings {
        let script = HistoryTranscript(folder.root, frames: start + ending)
        await #expect(throws: (any Error).self) {
            try await GitRepository(makeProcess: script.make).itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")])
        }
        script.expectComplete()
    }
}

@Test func itemHistoryMalformedRecordsAndGitFailuresThrow() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let validStart = startup(folder.root, revisions: historyA + "\n", limit: 1)
    let treeArgs = ["ls-tree", "-z", "--full-tree", historyA, "--", "file"]
    let scripts = [
        Array(validStart.prefix(1)) + [.init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], "--bad\n")],
        Array(validStart.prefix(2)) + [.init(["rev-list", "--parents", "--max-count=2", historyA], historyB + "\n")],
        validStart + [.init(treeArgs, "100644 blob \(historyX)\tfile")],
        validStart + [.init(treeArgs, tree("unexpected", historyX))],
        validStart + [.init(treeArgs, tree("file", historyX) + tree("file", historyX))],
        validStart + [.init(treeArgs, tree("file", historyX)), .init(metadataArguments(historyA), "\(historyA)\0Author\0bad date\0Subject\0")],
        validStart + [.init(treeArgs, "missing object", status: 128)],
        validStart + [HistoryFrame(arguments: treeArgs, data: Data([0xff, 0]), status: 0)]
    ]
    for frames in scripts {
        let script = HistoryTranscript(folder.root, frames: frames)
        await #expect(throws: (any Error).self) {
            try await GitRepository(makeProcess: script.make).itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")], commitLimit: 1)
        }
        script.expectComplete()
    }
}

@Test func itemHistoryCancellationDrainsActiveChildAndStartsNoNextCall() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let child = HistoryBlockedChild()
    defer { child.release.signal() }
    let calls = HistoryCallCount()
    let repository = GitRepository(makeProcess: { _ in calls.increment(); return child })
    let task = Task { try await repository.itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")]) }
    defer { task.cancel() }
    try await child.started.wait()
    task.cancel()
    #expect(child.terminationCount == 1)
    #expect(!child.reaped)
    child.release.signal()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(child.reaped)
    #expect(calls.value == 1)
}

@Test func itemHistoryCancellationAtCommandCreationNeverLaunchesOrContinues() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let calls = HistoryCallCount()
    let repository = GitRepository(makeProcess: { _ in
        calls.increment()
        withUnsafeCurrentTask { $0?.cancel() }
        return HistoryChild(output: GitInspectionOutput(data: Data(), status: 0))
    })
    let task = Task { try await repository.itemHistory(in: folder.root, items: [folder.root.appendingPathComponent("file")]) }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(calls.value == 1)
}

// These fixtures execute only when the manager runs this test target. All writes are owned.
@Test func itemHistoryRealGitMetadataDirectoriesSymlinksModesLiteralNamesAndCap() async throws {
    let fixture = try HistoryGitFixture()
    defer { fixture.folder.cleanup() }
    let names = ["old", "new", "directory/child", "target", "日本語\n:name*.txt", ":literal", "tab\tfile", "literal%00"]
    for name in names { try fixture.write(name, "initial") }
    try FileManager.default.createSymbolicLink(atPath: fixture.url("link").path, withDestinationPath: "target")
    let original = try fixture.commit("Initial subject\n\nBody must not be the subject", author: "Original author", date: "2001-02-03T04:05:06+00:00")
    try fixture.write("new", "new content")
    try fixture.write("directory/child", "child changed")
    try fixture.write("target", "target changed independently")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.url("old").path)
    let recent = try fixture.commit("Recent subject", author: "Recent author", date: "2002-03-04T05:06:07+00:00")
    try fixture.write(".mailmap", "Mapped author <mapped@example.test> <author@example.test>\n")
    _ = try fixture.git(["config", "log.mailmap", "true"])
    _ = try fixture.git(["config", "log.showSignature", "true"])
    _ = try fixture.git(["config", "notes.displayRef", "refs/notes/commits"])
    _ = try fixture.git(["notes", "add", "-m", "Must not enter metadata", recent])
    let requested = ["old", "new", "directory", "link", "日本語\n:name*.txt", ":literal", "tab\tfile", "literal%00", "untracked"]
    let repository = GitRepository()
    let result = try #require(await repository.itemHistory(in: fixture.folder.root, items: requested.map(fixture.url)))
    #expect(result.capturedHEAD == recent)
    #expect(commit(result.items[0].outcome)?.fullSHA == original)
    #expect(commit(result.items[0].outcome)?.authorName == "Original author")
    #expect(commit(result.items[0].outcome)?.subject == "Initial subject")
    #expect(commit(result.items[0].outcome)?.authorDate == ISO8601DateFormatter().date(from: "2001-02-03T04:05:06+00:00"))
    #expect(commit(result.items[1].outcome)?.fullSHA == recent)
    #expect(commit(result.items[2].outcome)?.fullSHA == recent)
    #expect(commit(result.items[3].outcome)?.fullSHA == original)
    for index in 4...7 { #expect(commit(result.items[index].outcome)?.fullSHA == original) }
    #expect(result.items[8].outcome == .noCommit)
    let capped = try #require(await repository.itemHistory(in: fixture.folder.root, items: [fixture.url("old"), fixture.url("new")], commitLimit: 1))
    #expect(capped.items[0].outcome == .historyLimit)
    #expect(commit(capped.items[1].outcome)?.fullSHA == recent)
}

@Test func itemHistoryRealGitRenameUnbornNestedFolderWorktreeAndIndependentCalls() async throws {
    let fixture = try HistoryGitFixture()
    defer { fixture.folder.cleanup() }
    let unborn = try #require(await GitRepository().itemHistory(in: fixture.folder.root, items: [fixture.url("not-yet")]))
    #expect(unborn.capturedHEAD == nil)
    #expect(unborn.items[0].outcome == .noCommit)
    try fixture.write("sub/old", "content")
    _ = try fixture.commit("Before rename")
    _ = try fixture.git(["mv", "sub/old", "sub/renamed"])
    let renamed = try fixture.commit("Rename")
    let worktreeLocation = fixture.url("owned-worktree")
    _ = try fixture.git(["worktree", "add", "--detach", worktreeLocation.path, renamed])
    let worktree = URL(fileURLWithPath: worktreeLocation.path).resolvingSymlinksInPath()
    let repository = GitRepository()
    async let a = repository.itemHistory(in: fixture.url("sub"), items: [fixture.url("sub/old"), fixture.url("sub/renamed")])
    async let b = repository.itemHistory(in: worktree.appendingPathComponent("sub"), items: [worktree.appendingPathComponent("sub/renamed")])
    let (firstValue, secondValue) = try await (a, b)
    let first = try #require(firstValue), second = try #require(secondValue)
    #expect(first.items[0].outcome == .noCommit)
    #expect(commit(first.items[1].outcome)?.fullSHA == renamed)
    #expect(commit(second.items[0].outcome)?.fullSHA == renamed)
    #expect(second.root == worktree)
}

@Test func itemHistoryRealGitMissingHeadObjectIsNotUnborn() async throws {
    let fixture = try HistoryGitFixture()
    defer { fixture.folder.cleanup() }
    try fixture.write("owned", "fixture")
    let head = try fixture.commit("Owned commit")
    let object = fixture.url(".git/objects/\(head.prefix(2))/\(head.dropFirst(2))")
    try FileManager.default.removeItem(at: object)
    await #expect(throws: (any Error).self) {
        try await GitRepository().itemHistory(in: fixture.folder.root, items: [fixture.url("owned")])
    }
}

private func commit(_ outcome: GitItemHistoryOutcome) -> GitItemCommit? {
    if case .commit(let metadata) = outcome { return metadata }
    return nil
}

private func tree(_ name: String, _ oid: String, mode: String = "100644") -> String {
    "\(mode) \(mode == "040000" ? "tree" : "blob") \(oid)\t\(name)\0"
}

private func metadataArguments(_ oid: String) -> [String] {
    ["show", "-s", "--no-show-signature", "--no-mailmap", "--no-notes", "--encoding=UTF-8", "--format=format:%H%x00%an%x00%aI%x00%s%x00", oid, "--"]
}

private func metadataFrame(_ oid: String, _ author: String, _ subject: String) -> HistoryFrame {
    let date = "2001-02-03T04:05:06+00:00"
    return HistoryFrame(metadataArguments(oid), "\(oid)\0\(author)\0\(date)\0\(subject)\0")
}

private func startup(_ root: URL, revisions: String, limit: Int) -> [HistoryFrame] {
    [.init(["rev-parse", "--show-toplevel"], root.path + "\n"),
     .init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], historyA + "\n"),
     .init(["rev-list", "--parents", "--max-count=\(limit + 1)", historyA], revisions)]
}

private struct HistoryFrame: Sendable {
    let arguments: [String]
    let data: Data
    let status: Int32

    init(_ arguments: [String], _ text: String, status: Int32 = 0) {
        self.init(arguments: arguments, data: Data(text.utf8), status: status)
    }

    init(arguments: [String], data: Data, status: Int32) {
        self.arguments = arguments
        self.data = data
        self.status = status
    }
}

private final class HistoryTranscript: @unchecked Sendable {
    private let root: URL
    private let frames: [HistoryFrame]
    private let lock = NSLock()
    private var recorded: [[String]] = []
    init(_ root: URL, frames: [HistoryFrame]) { self.root = root; self.frames = frames }
    var calls: [[String]] { lock.withLock { recorded } }

    func make(_ arguments: [String]) -> any GitInspectionChild {
        let index = lock.withLock { let index = recorded.count; recorded.append(arguments); return index }
        guard index < frames.count else {
            Issue.record("Unexpected command: \(arguments)")
            return HistoryChild(output: GitInspectionOutput(data: Data(), status: 99))
        }
        let frame = frames[index]
        #expect(arguments == ["--no-optional-locks", "-c", "core.fsmonitor=false", "--no-lazy-fetch", "--literal-pathspecs", "-C", root.path] + frame.arguments)
        return HistoryChild(output: GitInspectionOutput(data: frame.data, status: frame.status))
    }

    func expectComplete() { #expect(calls.count == frames.count) }
}

private final class HistoryChild: GitInspectionChild, Sendable {
    let output: GitInspectionOutput
    init(output: GitInspectionOutput) { self.output = output }
    func launch() {}
    func collect() -> GitInspectionOutput { output }
    func terminate() {}
}

private enum HistoryTestError: Error { case deadline, git(Int32, String) }

private final class HistorySignal: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    private var continuation: CheckedContinuation<Void, any Error>?
    func signal() {
        let pending = lock.withLock { open = true; let pending = continuation; continuation = nil; return pending }
        pending?.resume()
    }
    func wait() async throws {
        try await withCheckedThrowingContinuation { waiter in
            let ready = lock.withLock { if open { return true }; continuation = waiter; return false }
            if ready { waiter.resume() }
            else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                    let pending = self.lock.withLock { let pending = self.continuation; self.continuation = nil; return pending }
                    pending?.resume(throwing: HistoryTestError.deadline)
                }
            }
        }
    }
}

private final class HistoryBlockedChild: GitInspectionChild, @unchecked Sendable {
    let started = HistorySignal()
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var terminations = 0
    private var collected = false
    var terminationCount: Int { lock.withLock { terminations } }
    var reaped: Bool { lock.withLock { collected } }
    func launch() {}
    func collect() throws -> GitInspectionOutput {
        started.signal()
        guard release.wait(timeout: .now() + 10) == .success else { throw HistoryTestError.deadline }
        lock.withLock { collected = true }
        return GitInspectionOutput(data: Data(), status: 143)
    }
    func terminate() { lock.withLock { terminations += 1 } }
}

private final class HistoryCallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

private struct HistoryFolder: Sendable {
    let root: URL
    init(marker: Bool) throws {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("GitItemHistory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: false)
        root = location.resolvingSymlinksInPath()
        do {
            if marker { try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: false) }
        } catch {
            cleanup()
            throw error
        }
    }
    func cleanup() {
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record("Owned fixture cleanup failed: \(error)") }
    }
}

private struct HistoryGitFixture: Sendable {
    let folder: HistoryFolder
    init() throws {
        folder = try HistoryFolder(marker: false)
        do {
            _ = try git(["init", "--initial-branch=main", "--template="])
            _ = try git(["config", "core.fileMode", "true"])
        } catch {
            folder.cleanup()
            throw error
        }
    }
    func url(_ path: String) -> URL { folder.root.appendingPathComponent(path) }
    func write(_ path: String, _ content: String) throws {
        try FileManager.default.createDirectory(at: url(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url(path))
    }
    func commit(_ message: String, author: String = "Fixture author", date: String = "2001-01-01T00:00:00+00:00") throws -> String {
        _ = try git(["add", "--all"])
        _ = try git(["commit", "--no-gpg-sign", "-m", message], environment: ["GIT_AUTHOR_NAME": author, "GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": "2020-01-01T00:00:00+00:00"])
        return try git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func git(_ arguments: [String], environment: [String: String] = [:]) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgSign=false", "-c", "tag.gpgSign=false", "-c", "user.name=Fixture committer", "-c", "user.email=committer@example.test", "-C", folder.root.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": folder.root.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_EMAIL": "author@example.test", "GIT_TERMINAL_PROMPT": "0"].merging(environment) { _, new in new }
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard process.terminationStatus == 0 else { throw HistoryTestError.git(process.terminationStatus, text) }
        return text
    }
}
