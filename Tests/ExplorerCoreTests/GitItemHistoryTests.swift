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
        configurationFrame(false),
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
    #expect(script.calls.count == 9)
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
    let script = HistoryTranscript(folder.root, frames: snapshotFrames(folder.root, name: "child"))
    let repository = GitRepository(makeProcess: script.make)
    let child = folder.root.appendingPathComponent("child")
    _ = try await repository.itemHistory(in: folder.root, items: [child], commitLimit: 1, cachePolicy: .reuseSnapshot)
    let invalid: [(URL, [URL], Int)] = [
        (folder.root, [], 128), (folder.root, [child], 0), (folder.root, [child], 257),
        (folder.root, Array(repeating: child, count: 65), 1),
        (folder.root, Array(repeating: folder.root.appendingPathComponent(String(repeating: "x", count: 2_048)), count: 64), 1),
        (folder.root, [folder.root], 1), (folder.root, [folder.root.deletingLastPathComponent().appendingPathComponent("sibling")], 1),
        (folder.root, [child.appendingPathComponent("nested")], 1),
        (folder.root, [URL(string: "file://server/tmp/child")!], 1),
        (URL(string: "https://example.com/folder")!, [child], 1),
        (folder.root, [folder.root.appendingPathComponent("bad\0name")], 1),
        (folder.root, [URL(string: folder.root.absoluteString + "/bad%00name")!], 1),
        (folder.root, [folder.root.appendingPathComponent(String(repeating: "x", count: 65_537))], 1)
    ]
    for (root, items, limit) in invalid {
        await #expect(throws: GitItemHistoryError.self) {
            try await repository.itemHistory(in: root, items: items, commitLimit: limit, cachePolicy: .reuseSnapshot)
        }
    }
    for rejected in [folder.root, folder.root.deletingLastPathComponent(), folder.root.appendingPathComponent(".git")] {
        await #expect(throws: GitItemHistoryError.self) {
            try await repository.itemHistory(in: folder.root, items: [child], commitLimit: 1,
                                             cachePolicy: .reuseSnapshot, isUbiquitous: { $0 == rejected })
        }
    }
    script.expectComplete()
}

@Test func itemHistoryDefaultAndExplicitReloadClearSnapshotAndThrowOlderObjectError() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let file = folder.root.appendingPathComponent("file")
    let freshFailure = startup(folder.root, revisions: "\(historyA) \(historyB)\n\(historyB)\n", limit: 1) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--", "file"], tree("file", historyX)),
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyB, "--", "file"], "missing older object", status: 128)
    ]
    for explicit in [false, true] {
        let script = HistoryTranscript(folder.root, frames: snapshotFrames(folder.root) + freshFailure + snapshotFrames(folder.root))
        let repository = GitRepository(makeProcess: script.make)
        _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
        await #expect(throws: NSError.self) {
            if explicit {
                _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reload)
            } else {
                _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1)
            }
        }
        _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
        script.expectComplete()
    }
}

@Test func itemHistorySnapshotProjectsAliasesOrderDuplicatesAndAllOutcomes() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let alias = folder.root.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder.root)
    try FileManager.default.createSymbolicLink(at: folder.root.appendingPathComponent("changed"),
                                             withDestinationURL: folder.root.deletingLastPathComponent())
    let names = ["changed", "old", "missing"]
    let frames = startup(folder.root, revisions: "\(historyA) \(historyB)\n\(historyB)\n", limit: 1) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--"] + names,
                     tree("changed", historyX, mode: "120000") + tree("old", historyX)),
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyB, "--", "changed", "old"], tree("old", historyX)),
        metadataFrame(historyA, "Original author", "Original subject")
    ]
    let preflight = Array(startup(folder.root, revisions: "", limit: 1).prefix(2))
    let script = HistoryTranscript(folder.root, frames: frames + [
        .init(["rev-parse", "--show-toplevel"], folder.root.path + "\n", at: alias.resolvingSymlinksInPath()),
        preflight[1]
    ])
    let repository = GitRepository(makeProcess: script.make)
    let original = try #require(await repository.itemHistory(in: folder.root, items: names.map { folder.root.appendingPathComponent($0) },
                                                            commitLimit: 1, cachePolicy: .reuseSnapshot))
    let urls = ["missing", "changed", "old"].map { alias.appendingPathComponent($0) }
    let duplicate = try #require(URL(string: alias.absoluteString + "/./changed"))
    let reused = try #require(await repository.itemHistory(in: alias, items: urls + [duplicate], commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(reused.items.map(\.url) == urls)
    #expect(reused.items.map(\.outcome) == [original.items[2].outcome, original.items[0].outcome, original.items[1].outcome])
    #expect(reused.items[0].outcome == .noCommit)
    #expect(commit(reused.items[1].outcome)?.subject == "Original subject")
    #expect(reused.items[2].outcome == .historyLimit)
    #expect(reused.examinedCommitCount == original.examinedCommitCount)
    #expect(reused.examinedCommitCount == 1)
    #expect(script.calls.count == frames.count + 2)
    script.expectComplete()
}

@Test func itemHistorySameHeadSnapshotKeepsOriginalGraphUntilReload() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let file = folder.root.appendingPathComponent("file")
    let original = startup(folder.root, revisions: "\(historyA) \(historyB)\n\(historyB)\n", limit: 1) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--", "file"], tree("file", historyX)),
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyB, "--", "file"], tree("file", historyX))
    ]
    // A shallow boundary or replacement graph can change while HEAD stays fixed.
    let script = HistoryTranscript(folder.root, frames: original + Array(original.prefix(2)) + snapshotFrames(folder.root))
    let repository = GitRepository(makeProcess: script.make)
    let first = try #require(await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot))
    let reused = try #require(await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(first.items[0].outcome == .historyLimit)
    #expect(reused.items[0].outcome == .historyLimit)
    let fresh = try #require(await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reload))
    #expect(commit(fresh.items[0].outcome)?.fullSHA == historyA)
    script.expectComplete()
}

@Test func itemHistorySnapshotRequiresExactRootHeadLimitPathsAndActor() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let file = folder.root.appendingPathComponent("file")
    let other = folder.root.appendingPathComponent("File")
    let script = HistoryTranscript(folder.root, frames:
        snapshotFrames(folder.root) + snapshotFrames(folder.root, limit: 2) +
        snapshotFrames(folder.root, name: "File", limit: 2) +
        snapshotFrames(folder.root, name: "File", limit: 2, head: historyB))
    let repository = GitRepository(makeProcess: script.make)
    _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 2, cachePolicy: .reuseSnapshot)
    _ = try await repository.itemHistory(in: folder.root, items: [other], commitLimit: 2, cachePolicy: .reuseSnapshot)
    _ = try await repository.itemHistory(in: folder.root, items: [other], commitLimit: 2, cachePolicy: .reuseSnapshot)
    script.expectComplete()

    let rootMiss = startup(folder.root, revisions: historyA + "\n", limit: 1)
    let parent = folder.root.deletingLastPathComponent()
    let relative = folder.root.lastPathComponent + "/file"
    let rootScript = HistoryTranscript(folder.root, frames: snapshotFrames(folder.root) + [
        .init(rootMiss[0].arguments, parent.path + "\n"),
        .init(rootMiss[1].arguments, historyA + "\n", at: parent),
        .init(rootMiss[2].arguments, "false\n", at: parent),
        .init(rootMiss[3].arguments, historyA + "\n", at: parent),
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", relative], tree(relative, historyX), at: parent),
        .init(metadataArguments(historyA), String(decoding: metadataFrame(historyA, "Author", "Other root").data, as: UTF8.self), at: parent)
    ])
    let rootRepository = GitRepository(makeProcess: rootScript.make)
    _ = try await rootRepository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    let changedRoot = try #require(await rootRepository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(changedRoot.root == parent)
    rootScript.expectComplete()

    let isolated = HistoryTranscript(folder.root, frames: snapshotFrames(folder.root) + snapshotFrames(folder.root))
    let firstActor = GitRepository(makeProcess: isolated.make)
    _ = try await firstActor.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    _ = try await GitRepository(makeProcess: isolated.make).itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    isolated.expectComplete()
}

@Test func itemHistorySnapshotNeverBypassesUnbornOrHeadErrorsOrCachesUnborn() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let file = folder.root.appendingPathComponent("file")
    let unborn: [HistoryFrame] = [
        .init(["rev-parse", "--show-toplevel"], folder.root.path + "\n"),
        .init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], "", status: 1),
        .init(["symbolic-ref", "--quiet", "HEAD"], "refs/heads/main\n"),
        .init(["show-ref", "--verify", "--quiet", "--", "refs/heads/main"], "", status: 1)
    ]
    let script = HistoryTranscript(folder.root, frames: snapshotFrames(folder.root) + [
        unborn[0], .init(unborn[1].arguments, "missing object", status: 128),
        unborn[0], unborn[1], unborn[2], .init(unborn[3].arguments, "")
    ] + unborn + unborn)
    let repository = GitRepository(makeProcess: script.make)
    _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    await #expect(throws: NSError.self) {
        try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    }
    await #expect(throws: GitItemHistoryError.self) {
        try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    }
    for _ in 0..<2 {
        let result = try #require(await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot))
        #expect(result.capturedHEAD == nil)
        #expect(result.items[0].outcome == .noCommit)
    }
    script.expectComplete()
}

@Test func itemHistorySnapshotDistinguishesCanonicalUnicodePathBytes() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    // Foundation preserves distinct path bytes for this canonically equivalent pair on macOS.
    let composed = "\u{2126}.txt", decomposed = "\u{03a9}.txt"
    #expect(composed == decomposed)
    #expect(Data(composed.utf8) != Data(decomposed.utf8))
    let script = HistoryTranscript(folder.root, frames:
        snapshotFrames(folder.root, name: composed, subject: "Composed") +
        snapshotFrames(folder.root, name: decomposed, subject: "Decomposed"))
    let repository = GitRepository(makeProcess: script.make)
    let first = try #require(await repository.itemHistory(in: folder.root, items: [folder.root.appendingPathComponent(composed)],
                                                         commitLimit: 1, cachePolicy: .reuseSnapshot))
    let second = try #require(await repository.itemHistory(in: folder.root, items: [folder.root.appendingPathComponent(decomposed)],
                                                          commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(commit(first.items[0].outcome)?.subject == "Composed")
    #expect(commit(second.items[0].outcome)?.subject == "Decomposed")
    script.expectComplete()
}

@Test func itemHistorySnapshotSubsetMissesAndInvalidationClearsEntry() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let file = folder.root.appendingPathComponent("file")
    let missing = folder.root.appendingPathComponent("missing")
    let pair = startup(folder.root, revisions: historyA + "\n", limit: 1) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--", "file", "missing"], tree("file", historyX)),
        metadataFrame(historyA, "Author", "Pair")
    ]
    let script = HistoryTranscript(folder.root, frames: pair + snapshotFrames(folder.root) + snapshotFrames(folder.root))
    let repository = GitRepository(makeProcess: script.make)
    _ = try await repository.itemHistory(in: folder.root, items: [file, missing], commitLimit: 1)
    _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    await repository.invalidateItemHistoryCache()
    _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot)
    script.expectComplete()
}

@Test func itemHistorySupersededReadsCannotInstallOrClearNewerSnapshots() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let file = folder.root.appendingPathComponent("file")
    for scenario in ["success", "olderPreflight", "invalidate", "failedReload", "newerCancellation", "olderCancellation", "olderError"] {
        let oldFrames = snapshotFrames(folder.root, subject: "Old")
        let blockedIndex = scenario == "olderPreflight" ? 1 : 3
        let child = HistoryBlockedChild(historyA + "\n", status: scenario == "olderError" ? 128 : 0)
        defer { child.release.signal() }
        let hasNewSnapshot = ["success", "olderPreflight", "olderCancellation", "olderError"].contains(scenario)
        let newer: [HistoryFrame]
        if hasNewSnapshot { newer = snapshotFrames(folder.root, subject: "New") }
        else if scenario == "failedReload" {
            newer = [.init(["rev-parse", "--show-toplevel"], "fresh failure", status: 128)]
        } else { newer = [] }
        let oldFinishes = !["olderCancellation", "olderError"].contains(scenario)
        let probe = snapshotFrames(folder.root, subject: "Probe")
        let script = HistoryTranscript(folder.root, frames: Array(oldFrames.prefix(blockedIndex)) + [
            .init(oldFrames[blockedIndex].arguments, "", child: child)
        ] + newer + (oldFinishes ? Array(oldFrames.dropFirst(blockedIndex + 1)) : []) + (hasNewSnapshot ? Array(probe.prefix(2)) : probe))
        let repository = GitRepository(makeProcess: script.make)
        let old = Task { try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot) }
        defer { old.cancel() }
        try await child.started.wait()
        if hasNewSnapshot {
            _ = try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reload)
        } else if scenario == "invalidate" {
            await repository.invalidateItemHistoryCache()
        } else if scenario == "failedReload" {
            await #expect(throws: NSError.self) {
                try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reload)
            }
        } else {
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reload)
            }
            await #expect(throws: CancellationError.self) { try await cancelled.value }
        }
        if scenario == "olderCancellation" {
            old.cancel()
            #expect(child.terminationCount == 1)
            #expect(!child.reaped)
        }
        child.release.signal()
        if scenario == "olderCancellation" {
            await #expect(throws: CancellationError.self) { try await old.value }
        } else if scenario == "olderError" {
            await #expect(throws: NSError.self) { try await old.value }
        } else {
            let result = try #require(await old.value)
            #expect(commit(result.items[0].outcome)?.subject == "Old")
        }
        #expect(child.reaped)
        let result = try #require(await repository.itemHistory(in: folder.root, items: [file], commitLimit: 1, cachePolicy: .reuseSnapshot))
        #expect(commit(result.items[0].outcome)?.subject == (hasNewSnapshot ? "New" : "Probe"))
        script.expectComplete()
    }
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
        Array(validStart.prefix(3)) + [.init(["rev-list", "--parents", "--max-count=2", historyA], historyB + "\n")],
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

@Test(arguments: [false, true])
func itemHistoryRealGitCanonicalUnicodePathsHaveIndependentHistories(precompose: Bool) async throws {
    let fixture = try HistoryGitFixture()
    defer { fixture.folder.cleanup() }
    let names = ["\u{2126}.txt", "\u{03a9}.txt"]
    #expect(names[0] == names[1])
    #expect(Data(names[0].utf8) != Data(names[1].utf8))
    _ = try fixture.git(["config", "core.precomposeUnicode", precompose ? "true" : "false"])
    try fixture.write("seed-original", "original content")
    try fixture.write("seed-changed", "changed content")
    let originalBlob = try fixture.git(["hash-object", "-w", "--", "seed-original"]).trimmingCharacters(in: .whitespacesAndNewlines)
    let changedBlob = try fixture.git(["hash-object", "-w", "--", "seed-changed"]).trimmingCharacters(in: .whitespacesAndNewlines)
    // Stage virtual paths because the filesystem can alias these two byte spellings.
    for name in names {
        _ = try fixture.git(["update-index", "--add", "--cacheinfo", "100644", originalBlob, name])
    }
    _ = try fixture.git(["commit", "--no-gpg-sign", "-m", "Original byte paths"])
    let original = try fixture.git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    _ = try fixture.git(["update-index", "--cacheinfo", "100644", changedBlob, names[1]])
    _ = try fixture.git(["commit", "--no-gpg-sign", "-m", "Change only Omega"])
    let recent = try fixture.git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    let indexed = try fixture.git(["ls-files", "-z"])
    #expect(indexed.split(separator: "\0").map { Data($0.utf8) } == [names[1], names[0]].map { Data($0.utf8) })
    let originalTree = try fixture.git(["ls-tree", "-z", "--full-tree", original])
    let recentTree = try fixture.git(["ls-tree", "-z", "--full-tree", recent])
    #expect(Data(originalTree.utf8) == Data((tree(names[1], originalBlob) + tree(names[0], originalBlob)).utf8))
    #expect(Data(recentTree.utf8) == Data((tree(names[1], changedBlob) + tree(names[0], originalBlob)).utf8))
    let repository = GitRepository()
    let urls = names.map(fixture.url)
    let first = try #require(await repository.itemHistory(in: fixture.folder.root, items: urls, cachePolicy: .reuseSnapshot))
    #expect(first.items.map { Data($0.url.lastPathComponent.utf8) } == names.map { Data($0.utf8) })
    #expect(first.items.map { commit($0.outcome)?.fullSHA } == [original, recent])
    let reused = try #require(await repository.itemHistory(in: fixture.folder.root, items: [urls[1], urls[0], urls[0]], cachePolicy: .reuseSnapshot))
    #expect(reused.items.map { Data($0.url.lastPathComponent.utf8) } == [names[1], names[0]].map { Data($0.utf8) })
    #expect(reused.items.map { commit($0.outcome)?.fullSHA } == [recent, original])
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

@Test(arguments: [false, true])
func itemHistoryBatchPreservesCanonicalUnicodePathBytesAndReuseOrder(precompose: Bool) async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let names = ["\u{2126}.txt", "\u{03a9}.txt"]
    #expect(names[0] == names[1])
    #expect(Data(names[0].utf8) != Data(names[1].utf8))
    let initial = startup(folder.root, revisions: "\(historyA) \(historyB)\n\(historyB)\n", limit: 128, precompose: precompose)
    let frames = initial + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--"] + names,
                     tree(names[0], historyX) + tree(names[1], historyY)),
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyB, "--"] + names,
                     tree(names[0], historyX) + tree(names[1], historyX)),
        metadataFrame(historyA, "New author", "Omega changed"),
        metadataFrame(historyB, "Original author", "Original entries")
    ] + Array(initial.prefix(2))
    let script = HistoryTranscript(folder.root, frames: frames)
    let repository = GitRepository(makeProcess: script.make)
    let urls = names.map { folder.root.appendingPathComponent($0) }
    let first = try #require(await repository.itemHistory(in: folder.root, items: urls, cachePolicy: .reuseSnapshot))
    #expect(first.items.count == 2)
    #expect(first.items.map { Data($0.url.lastPathComponent.utf8) } == names.map { Data($0.utf8) })
    #expect(first.items.map { commit($0.outcome)?.fullSHA } == [historyB, historyA])
    let repeated = try #require(await repository.itemHistory(in: folder.root, items: [urls[1], urls[0], urls[0]], cachePolicy: .reuseSnapshot))
    #expect(repeated.items.count == 2)
    #expect(repeated.items.map { commit($0.outcome)?.fullSHA } == [historyA, historyB])
    script.expectComplete()
}

@Test func itemHistoryRejectsUnexpectedCanonicalEquivalentTreePathBytes() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let requested = "\u{2126}.txt"
    let unexpected = "\u{03a9}.txt"
    #expect(requested == unexpected)
    #expect(Data(requested.utf8) != Data(unexpected.utf8))
    let script = HistoryTranscript(folder.root, frames: startup(folder.root, revisions: historyA + "\n", limit: 1) + [
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", requested], tree(unexpected, historyX))
    ])
    await #expect {
        try await GitRepository(makeProcess: script.make).itemHistory(in: folder.root,
            items: [folder.root.appendingPathComponent(requested)], commitLimit: 1)
    } throws: { error in
        if case GitItemHistoryError.malformedOutput = error { return true }
        return false
    }
    script.expectComplete()
}

@Test func itemHistoryRejectsCanonicalEquivalentByteDistinctParentsBeforeGit() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let parent = folder.root.appendingPathComponent("\u{2126}", isDirectory: true)
    let other = folder.root.appendingPathComponent("\u{03a9}", isDirectory: true)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
    #expect(parent.path == other.path)
    #expect(Data(parent.standardizedFileURL.path.utf8) != Data(other.standardizedFileURL.path.utf8))
    for items in [[parent.appendingPathComponent("file"), other.appendingPathComponent("file")],
                  [other.appendingPathComponent("file")]] {
        let script = HistoryTranscript(folder.root, frames: [])
        await #expect {
            try await GitRepository(makeProcess: script.make).itemHistory(in: parent, items: items)
        } throws: { error in
            if case GitItemHistoryError.invalidRequest = error { return true }
            return false
        }
        script.expectComplete()
    }
}

@Test func itemHistoryPrecomposesEntireNestedRelativePath() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let nested = folder.root.appendingPathComponent("cafe\u{301}")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
    let url = nested.appendingPathComponent("re\u{301}sume\u{301}.txt")
    let gitPath = "caf\u{e9}/r\u{e9}sum\u{e9}.txt"
    let start = startup(folder.root, revisions: historyA + "\n", limit: 1, precompose: true)
    let script = HistoryTranscript(folder.root, frames: [
        .init(start[0].arguments, folder.root.path + "\n", at: nested)
    ] + Array(start.dropFirst()) + [
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", gitPath], tree(gitPath, historyX)),
        metadataFrame(historyA, "Author", "Nested accent")
    ])
    let result = try #require(await GitRepository(makeProcess: script.make).itemHistory(in: nested, items: [url], commitLimit: 1))
    #expect(Data(result.items[0].url.path.utf8) == Data(url.path.utf8))
    #expect(commit(result.items[0].outcome)?.fullSHA == historyA)
    script.expectComplete()
}

@Test func itemHistoryNormalizedAliasesCollapseDuplicatesAndProjectFirstRequestURL() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let names = ["cafe\u{301}.txt", "caf\u{e9}.txt"]
    let urls = names.map { folder.root.appendingPathComponent($0) }
    #expect(urls.map { Data($0.standardizedFileURL.lastPathComponent.utf8) } == [Data(names[0].utf8), Data(names[0].utf8)])
    let initial = startup(folder.root, revisions: historyA + "\n", limit: 1, precompose: true) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--", names[1]], tree(names[1], historyX)),
        metadataFrame(historyA, "Author", "Shared Git path")
    ]
    let script = HistoryTranscript(folder.root, frames: initial + Array(initial.prefix(2)) + Array(initial.prefix(2)))
    let repository = GitRepository(makeProcess: script.make)
    let first = try #require(await repository.itemHistory(in: folder.root, items: urls + [urls[0]], commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(first.items.count == 1)
    #expect(Data(first.items[0].url.absoluteString.utf8) == Data(urls[0].absoluteString.utf8))
    #expect(commit(first.items[0].outcome)?.fullSHA == historyA)
    let warm = try #require(await repository.itemHistory(in: folder.root, items: Array(urls.reversed()), commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(warm.items.count == 1)
    #expect(Data(warm.items[0].url.absoluteString.utf8) == Data(urls[1].absoluteString.utf8))
    #expect(script.calls.count == initial.count + 2)
    let subset = try #require(await repository.itemHistory(in: folder.root, items: [urls[0]], commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(subset.items.count == 1)
    #expect(Data(subset.items[0].url.absoluteString.utf8) == Data(urls[0].absoluteString.utf8))
    #expect(commit(subset.items[0].outcome)?.fullSHA == historyA)
    script.expectComplete()
}

@Test func itemHistoryConfigurationChangesApplyOnFreshReadsButPreserveSnapshot() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let raw = "cafe\u{301}.txt", converted = "caf\u{e9}.txt"
    let url = folder.root.appendingPathComponent(raw)
    let enabled = startup(folder.root, revisions: historyA + "\n", limit: 1, precompose: true) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--", converted], tree(converted, historyX)),
        metadataFrame(historyA, "Author", "Configured accent")
    ]
    let disabled = startup(folder.root, revisions: historyA + "\n", limit: 1) + [
        HistoryFrame(["ls-tree", "-z", "--full-tree", historyA, "--", raw], "")
    ]
    let script = HistoryTranscript(folder.root, frames: enabled + Array(enabled.prefix(2)) + disabled + enabled)
    let repository = GitRepository(makeProcess: script.make)
    let first = try #require(await repository.itemHistory(in: folder.root, items: [url], commitLimit: 1, cachePolicy: .reuseSnapshot))
    let warm = try #require(await repository.itemHistory(in: folder.root, items: [url], commitLimit: 1, cachePolicy: .reuseSnapshot))
    #expect(warm.items[0].outcome == first.items[0].outcome)
    #expect(script.calls.count == enabled.count + 2)
    let fresh = try #require(await repository.itemHistory(in: folder.root, items: [url], commitLimit: 1))
    #expect(fresh.items[0].outcome == .noCommit)
    let restored = try #require(await repository.itemHistory(in: folder.root, items: [url], commitLimit: 1, cachePolicy: .reload))
    #expect(commit(restored.items[0].outcome)?.subject == "Configured accent")
    script.expectComplete()
}

@Test func itemHistoryMissingConfigurationIsLiteralAndMalformedConfigurationThrows() async throws {
    let folder = try HistoryFolder(marker: true)
    defer { folder.cleanup() }
    let raw = "cafe\u{301}.txt", unexpected = "caf\u{e9}.txt"
    let start = startup(folder.root, revisions: historyA + "\n", limit: 1)
    let arguments = start[2].arguments
    let missing = HistoryTranscript(folder.root, frames: Array(start.prefix(2)) + [
        .init(arguments, "", status: 1)
    ] + Array(start.dropFirst(3)) + [
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", raw], tree(raw, historyX)),
        metadataFrame(historyA, "Author", "Literal missing config")
    ])
    let result = try #require(await GitRepository(makeProcess: missing.make).itemHistory(in: folder.root,
        items: [folder.root.appendingPathComponent(raw)], commitLimit: 1))
    #expect(commit(result.items[0].outcome)?.fullSHA == historyA)
    missing.expectComplete()
    let literal = HistoryTranscript(folder.root, frames: start + [
        .init(["ls-tree", "-z", "--full-tree", historyA, "--", raw], tree(unexpected, historyX))
    ])
    await #expect(throws: GitItemHistoryError.self) {
        try await GitRepository(makeProcess: literal.make).itemHistory(in: folder.root,
            items: [folder.root.appendingPathComponent(raw)], commitLimit: 1)
    }
    literal.expectComplete()
    let malformed: [HistoryFrame] = [
        .init(arguments, "invalid boolean", status: 128),
        .init(arguments, "yes\n"), .init(arguments, "true"), .init(arguments, "false\n", status: 1)
    ]
    for frame in malformed {
        let script = HistoryTranscript(folder.root, frames: Array(start.prefix(2)) + [frame])
        await #expect(throws: (any Error).self) {
            try await GitRepository(makeProcess: script.make).itemHistory(in: folder.root,
                items: [folder.root.appendingPathComponent(raw)], commitLimit: 1)
        }
        script.expectComplete()
    }
}

@Test func itemHistoryRealGitDefaultTrueAccentedFileAndNestedFolder() async throws {
    let fixture = try HistoryGitFixture()
    defer { fixture.folder.cleanup() }
    // macOS git init detects the filesystem and writes its precomposition default.
    #expect(try fixture.git(["config", "--type=bool", "--get", "core.precomposeUnicode"]) == "true\n")
    let name = "cafe\u{301}.txt", nested = "re\u{301}pertoire"
    try fixture.write(name, "accented file")
    try fixture.write(nested + "/" + name, "nested accented file")
    let original = try fixture.commit("Accented paths")
    let repository = GitRepository()
    let root = try #require(await repository.itemHistory(in: fixture.folder.root, items: [fixture.url(name), fixture.url(nested)]))
    #expect(root.items.map { commit($0.outcome)?.fullSHA } == [original, original])
    let child = try #require(await repository.itemHistory(in: fixture.url(nested), items: [fixture.url(nested + "/" + name)]))
    #expect(commit(child.items[0].outcome)?.fullSHA == original)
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

private func configurationFrame(_ precompose: Bool) -> HistoryFrame {
    .init(["config", "--type=bool", "--get", "core.precomposeUnicode"], precompose ? "true\n" : "false\n")
}

private func startup(_ root: URL, revisions: String, limit: Int, head: String = historyA,
                     precompose: Bool = false) -> [HistoryFrame] {
    [.init(["rev-parse", "--show-toplevel"], root.path + "\n"),
     .init(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], head + "\n"),
     configurationFrame(precompose),
     .init(["rev-list", "--parents", "--max-count=\(limit + 1)", head], revisions)]
}

private func snapshotFrames(_ root: URL, name: String = "file", limit: Int = 1,
                            head: String = historyA, subject: String = "Snapshot") -> [HistoryFrame] {
    startup(root, revisions: head + "\n", limit: limit, head: head) + [
        .init(["ls-tree", "-z", "--full-tree", head, "--", name], tree(name, historyX)),
        metadataFrame(head, "Author", subject)
    ]
}

private struct HistoryFrame: Sendable {
    let arguments: [String]
    let data: Data
    let status: Int32
    let child: HistoryBlockedChild?
    let directory: URL?

    init(_ arguments: [String], _ text: String, status: Int32 = 0, child: HistoryBlockedChild? = nil, at directory: URL? = nil) {
        self.init(arguments: arguments, data: Data(text.utf8), status: status, child: child, directory: directory)
    }

    init(arguments: [String], data: Data, status: Int32, child: HistoryBlockedChild? = nil, directory: URL? = nil) {
        self.arguments = arguments
        self.data = data
        self.status = status
        self.child = child
        self.directory = directory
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
        let expected = ["--no-optional-locks", "-c", "core.fsmonitor=false", "--no-lazy-fetch", "--literal-pathspecs", "-C", (frame.directory ?? root).path] + frame.arguments
        #expect(arguments.map { Data($0.utf8) } == expected.map { Data($0.utf8) })
        if let child = frame.child { return child }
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
    private let output: GitInspectionOutput
    init(_ text: String = "", status: Int32 = 143) {
        output = GitInspectionOutput(data: Data(text.utf8), status: status)
    }
    var terminationCount: Int { lock.withLock { terminations } }
    var reaped: Bool { lock.withLock { collected } }
    func launch() {}
    func collect() throws -> GitInspectionOutput {
        started.signal()
        guard release.wait(timeout: .now() + 10) == .success else { throw HistoryTestError.deadline }
        lock.withLock { collected = true }
        return output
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
