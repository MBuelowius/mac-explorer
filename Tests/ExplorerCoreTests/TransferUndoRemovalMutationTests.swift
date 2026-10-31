import Foundation
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore

private struct UndoRemovalVolumeFixture: Sendable {
    let root: URL
    let current: URL
    let external: URL
    var originalA: URL { root.appendingPathComponent("source.txt") }
    var currentA: URL { current.appendingPathComponent("source.txt") }
    var originalB: URL { external.appendingPathComponent("second.txt") }
    var currentB: URL { current.appendingPathComponent("second.txt") }

    init() throws {
        let manager = FileManager.default
        let path = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"])
        try #require(path.hasPrefix("/"), "Supply an explicit absolute ExFAT mount root.")
        let mount = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        var mounted = statfs()
        try #require(statfs(mount.path, &mounted) == 0)
        let mountPath = withUnsafeBytes(of: mounted.f_mntonname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        try #require(mount == URL(fileURLWithPath: mountPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath(),
                     "The supplied path must be the actual mount root.")
        let externalFormat = withUnsafeBytes(of: mounted.f_fstypename) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        try #require(externalFormat == "exfat", "The explicit mount must use ExFAT.")
        let cache = try #require(manager.urls(for: .cachesDirectory, in: .userDomainMask).first)
        var cached = statfs()
        try #require(statfs(cache.path, &cached) == 0)
        let cacheFormat = withUnsafeBytes(of: cached.f_fstypename) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        try #require(cacheFormat == "apfs", "The fixture caches directory must use APFS.")
        root = cache.appendingPathComponent("MacExplorerUndoRemoval-\(UUID().uuidString)", isDirectory: true)
        current = root.appendingPathComponent("current", isDirectory: true)
        external = mount.appendingPathComponent("UndoRemoval-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        var externalCreated = false
        do {
            try manager.createDirectory(at: current, withIntermediateDirectories: false)
            try manager.createDirectory(at: external, withIntermediateDirectories: false)
            externalCreated = true
            let rootID = try #require(try root.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let cacheID = try #require(try cache.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let currentID = try #require(try current.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let externalID = try #require(try external.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let mountID = try #require(try mount.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            try #require(rootID == cacheID && rootID == currentID && rootID != externalID && externalID == mountID)
            var rootStat = stat(), currentStat = stat(), externalStat = stat(), mountStat = stat()
            try #require(lstat(root.path, &rootStat) == 0 && lstat(current.path, &currentStat) == 0)
            try #require(lstat(external.path, &externalStat) == 0 && lstat(mount.path, &mountStat) == 0)
            try #require(rootStat.st_dev == currentStat.st_dev && rootStat.st_dev != externalStat.st_dev)
            try #require(externalStat.st_dev == mountStat.st_dev)
        } catch {
            if externalCreated { _ = rmdir(external.path) }
            _ = rmdir(current.path)
            _ = rmdir(root.path)
            throw error
        }
    }

    func cleanup() {
        // Unlink only fixture filenames; unexpected entries keep their directories alive.
        for file in [originalA, currentA, originalB, currentB] { _ = unlink(file.path) }
        _ = rmdir(current.path)
        _ = rmdir(external.path)
        _ = rmdir(root.path)
    }
}

private enum UndoRemovalMutationCase: CaseIterable, Sendable {
    case changedContent
    case unchanged
}

private struct UndoRemovalHookObservation: Sendable {
    var attempts = 0
    var bindingsObserved = false
    var mutationWritten = false
    var identityAndModeRetained = false
    var failure: String?
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil),
      arguments: UndoRemovalMutationCase.allCases)
private func mixedVolumeUndoRevalidatesLaterRemovalAfterGroupPreflight(_ scenario: UndoRemovalMutationCase) async throws {
    let fixture = try UndoRemovalVolumeFixture()
    defer { fixture.cleanup() }
    let manager = FileManager.default
    let originalA = Data("original source bytes".utf8)
    let changedA = Data("modified source bytes".utf8)
    let originalB = Data("original second bytes".utf8)
    try #require(changedA != originalA && changedA.count == originalA.count)
    try originalA.write(to: fixture.originalA)
    let forward = FileOperations()
    let copiedA = try await forward.transfer([fixture.originalA], to: fixture.current, mode: .copy,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(copiedA.record.completed == 1 && copiedA.undo.count == 1,
                 "COPY setup must complete and issue a receipt; strict mode verification remains unchanged.")
    let later = try #require(copiedA.undo.first)
    guard case .remove = later.inverse else {
        Issue.record("The forward COPY must issue a remove inverse.")
        return
    }
    try #require(later.location == fixture.currentA)
    try originalB.write(to: fixture.originalB)
    var originalBStat = stat()
    try #require(lstat(fixture.originalB.path, &originalBStat) == 0)
    let movedB = try await forward.transfer([fixture.originalB], to: fixture.current, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(movedB.record.completed == 1 && movedB.undo.count == 1,
                 "ExFAT-to-APFS MOVE setup must complete with strict mode compatibility; no mode adjustment is permitted.")
    let first = try #require(movedB.undo.first)
    guard case .move(let firstRestored) = first.inverse else {
        Issue.record("The forward MOVE must issue a move inverse.")
        return
    }
    try #require(first.location == fixture.currentB && firstRestored == fixture.originalB)
    try #require(!manager.fileExists(atPath: firstRestored.path))
    try #require(try Data(contentsOf: fixture.originalA) == originalA)
    try #require(try Data(contentsOf: later.location) == originalA)
    try #require(try Data(contentsOf: first.location) == originalB)
    let rootID = try #require(try fixture.root.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    let currentID = try #require(try fixture.current.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    let firstID = try #require(try first.location.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    let laterID = try #require(try later.location.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    let originalAID = try #require(try fixture.originalA.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    let restoreID = try #require(try firstRestored.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    try #require(rootID == currentID && firstID == currentID && laterID == currentID && originalAID == rootID)
    try #require(firstID != restoreID)
    var firstStat = stat(), laterStat = stat(), sourceAStat = stat(), currentStat = stat()
    try #require(lstat(first.location.path, &firstStat) == 0 && lstat(later.location.path, &laterStat) == 0)
    try #require(lstat(fixture.originalA.path, &sourceAStat) == 0 && lstat(fixture.current.path, &currentStat) == 0)
    try #require(firstStat.st_dev == currentStat.st_dev && laterStat.st_dev == currentStat.st_dev)
    try #require(sourceAStat.st_dev == laterStat.st_dev && sourceAStat.st_ino != laterStat.st_ino)
    try #require(firstStat.st_dev != originalBStat.st_dev)
    try #require(firstStat.st_mode == originalBStat.st_mode && laterStat.st_mode == sourceAStat.st_mode,
                 "COPY and MOVE must preserve compatible modes without weakening verification.")
    let expectedDevice = laterStat.st_dev, expectedInode = laterStat.st_ino, expectedMode = laterStat.st_mode
    let originalAInode = sourceAStat.st_ino, originalAMode = sourceAStat.st_mode
    let firstDevice = firstStat.st_dev, firstInode = firstStat.st_ino, firstMode = firstStat.st_mode
    let externalDevice = originalBStat.st_dev
    let hook = Mutex(UndoRemovalHookObservation())
    let operations = FileOperations(journal: nil, recycle: { _ in
        throw CocoaError(.featureUnsupported)
    }, postCommitMove: nil, postCommitUndoMove: { currentSource in
        let once = hook.withLock { $0.attempts += 1; return $0.attempts == 1 }
        guard once else { return }
        do {
            try #require(currentSource == first.location && currentSource == fixture.currentB)
            try #require(try Data(contentsOf: firstRestored) == originalB)
            try #require(try Data(contentsOf: currentSource) == originalB)
            try #require(try Data(contentsOf: fixture.originalA) == originalA)
            try #require(try Data(contentsOf: later.location) == originalA)
            let restoredID = try #require(try firstRestored.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let externalID = try #require(try fixture.external.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let currentSourceID = try #require(try currentSource.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let laterCurrentID = try #require(try later.location.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let sourceID = try #require(try fixture.originalA.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            try #require(restoredID == externalID && currentSourceID != restoredID)
            try #require(currentSourceID == laterCurrentID && laterCurrentID == sourceID)
            var restored = stat(), firstCurrent = stat(), source = stat(), before = stat(), after = stat()
            try #require(lstat(firstRestored.path, &restored) == 0 && lstat(currentSource.path, &firstCurrent) == 0)
            try #require(lstat(fixture.originalA.path, &source) == 0 && lstat(later.location.path, &before) == 0)
            try #require(restored.st_dev == externalDevice && restored.st_mode == firstMode)
            try #require(firstCurrent.st_dev == firstDevice && firstCurrent.st_ino == firstInode && firstCurrent.st_mode == firstMode)
            try #require(source.st_dev == expectedDevice && source.st_ino == originalAInode && source.st_mode == originalAMode)
            try #require(before.st_dev == expectedDevice && before.st_ino == expectedInode && before.st_mode == expectedMode)
            hook.withLock { $0.bindingsObserved = true }
            if scenario == .changedContent {
                let writer = try FileHandle(forWritingTo: later.location)
                do {
                    try writer.write(contentsOf: changedA)
                    try #require(fsync(writer.fileDescriptor) == 0)
                } catch {
                    try? writer.close()
                    throw error
                }
                try writer.close()
                try #require(try Data(contentsOf: later.location) == changedA)
                hook.withLock { $0.mutationWritten = true }
            }
            try #require(lstat(later.location.path, &after) == 0)
            try #require(after.st_dev == before.st_dev && after.st_ino == before.st_ino && after.st_mode == before.st_mode)
            try #require(try Data(contentsOf: later.location) == (scenario == .changedContent ? changedA : originalA))
            try #require(try Data(contentsOf: fixture.originalA) == originalA)
            try #require(try Data(contentsOf: currentSource) == originalB)
            hook.withLock { $0.identityAndModeRetained = true }
        } catch {
            hook.withLock { $0.failure = error.localizedDescription }
        }
    })
    var rejected = false
    var succeeded = false
    var unexpectedFailure: String?
    // Undo reverses this order: restore B across volumes, then remove the copied A.
    do {
        try await operations.undo([later, first])
        succeeded = true
    } catch ExplorerError.changedSinceOperation {
        rejected = true
    } catch {
        unexpectedFailure = error.localizedDescription
    }
    let changed = scenario == .changedContent
    #expect(unexpectedFailure == nil)
    #expect(rejected == changed, "Changed content must reject the later remove inverse.")
    #expect(succeeded == !changed, "The unchanged control must complete successfully.")
    let retainedA = manager.fileExists(atPath: later.location.path)
    #expect(retainedA == changed, "Record a missing changed A without throwing before outcome classification.")
    let observed = hook.withLock { $0 }
    #expect(observed.attempts == 1, "The first cross-volume inverse must invoke the hook exactly once.")
    #expect(observed.failure == nil, "Hook setup or observation failed: \(observed.failure ?? "none")")
    #expect(observed.bindingsObserved && observed.identityAndModeRetained)
    #expect(observed.mutationWritten == changed)
    if retainedA {
        #expect(try Data(contentsOf: later.location) == (changed ? changedA : originalA))
        var retained = stat()
        let hasIdentity = lstat(later.location.path, &retained) == 0
        #expect(hasIdentity)
        if hasIdentity {
            #expect(retained.st_dev == expectedDevice && retained.st_ino == expectedInode && retained.st_mode == expectedMode)
        }
    }
    #expect(!manager.fileExists(atPath: first.location.path), "The first inverse must remove its unchanged current source normally.")
    for (file, bytes) in [(fixture.originalA, originalA), (firstRestored, originalB)] {
        let present = manager.fileExists(atPath: file.path)
        #expect(present)
        if present { #expect(try Data(contentsOf: file) == bytes) }
    }
    var finalA = stat(), finalB = stat()
    let hasOriginalA = lstat(fixture.originalA.path, &finalA) == 0
    let hasRestoredB = lstat(firstRestored.path, &finalB) == 0
    #expect(hasOriginalA && hasRestoredB)
    if hasOriginalA {
        #expect(finalA.st_dev == expectedDevice && finalA.st_ino == originalAInode && finalA.st_mode == originalAMode)
    }
    if hasRestoredB { #expect(finalB.st_dev == externalDevice && finalB.st_mode == firstMode) }
    #expect(try manager.contentsOfDirectory(atPath: fixture.root.path).sorted() == ["current", "source.txt"])
    #expect(try manager.contentsOfDirectory(atPath: fixture.external.path) == ["second.txt"])
    #expect(try manager.contentsOfDirectory(atPath: fixture.current.path) == (changed ? ["source.txt"] : []))
    for directory in [fixture.root, fixture.current, fixture.external] {
        #expect(try !manager.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix(".mac-explorer-") })
    }
}
