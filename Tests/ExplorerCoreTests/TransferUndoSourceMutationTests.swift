import Foundation
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore

private struct UndoSourceMutationVolumeFixture: Sendable {
    let root: URL
    let destination: URL
    let source: URL
    let target: URL
    let operations = FileOperations()
    var secondSource: URL { root.appendingPathComponent("second.txt") }
    var secondTarget: URL { destination.appendingPathComponent("second.txt") }
    var replacement: URL { destination.appendingPathComponent("replacement.txt") }
    var sourceTree: URL { root.appendingPathComponent("tree", isDirectory: true) }
    var targetTree: URL { destination.appendingPathComponent("tree", isDirectory: true) }

    init() throws {
        let manager = FileManager.default
        let path = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"])
        try #require(path.hasPrefix("/"))
        let mount = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        var mounted = statfs()
        try #require(statfs(mount.path, &mounted) == 0)
        let mountPath = withUnsafeBytes(of: mounted.f_mntonname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        try #require(mount == URL(fileURLWithPath: mountPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath())
        let cache = try #require(manager.urls(for: .cachesDirectory, in: .userDomainMask).first)
        root = cache.appendingPathComponent("MacExplorerUndoSourceMutation-\(UUID().uuidString)", isDirectory: true)
        destination = mount.appendingPathComponent("Fixture-\(UUID().uuidString)", isDirectory: true)
        source = root.appendingPathComponent("source.txt")
        target = destination.appendingPathComponent("source.txt")
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        var destinationCreated = false
        do {
            try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            destinationCreated = true
            let sourceID = try #require(try root.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let targetID = try #require(try destination.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            try #require(sourceID != targetID)
            var sourceStat = stat(), targetStat = stat(), fileSystem = statfs()
            try #require(lstat(root.path, &sourceStat) == 0 && lstat(destination.path, &targetStat) == 0)
            try #require(sourceStat.st_dev != targetStat.st_dev)
            try #require(statfs(root.path, &fileSystem) == 0)
            let format = withUnsafeBytes(of: fileSystem.f_fstypename) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            try #require(format == "apfs")
        } catch {
            // Empty-directory removal leaves any unexpected entries untouched.
            if destinationCreated { _ = rmdir(destination.path) }
            _ = rmdir(root.path)
            throw error
        }
    }

    func cleanup() {
        _ = unlink(source.path)
        _ = unlink(target.path)
        _ = unlink(secondSource.path)
        _ = unlink(secondTarget.path)
        _ = unlink(replacement.path)
        for tree in [sourceTree, targetTree] {
            _ = unlink(tree.appendingPathComponent("nested/file.txt").path)
            _ = rmdir(tree.appendingPathComponent("nested").path)
            _ = rmdir(tree.path)
        }
        _ = rmdir(destination.path)
        _ = rmdir(root.path)
    }

    func prepareCompatibleSource() async throws -> Data {
        let manager = FileManager.default
        let original = Data("original source bytes".utf8)
        try original.write(to: source)
        let copied = try await operations.transfer([source], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { _ in })
        try #require(copied.record.completed == 1 && copied.undo.count == 1)
        try #require(try Data(contentsOf: target) == original)
        let mode = try #require(try manager.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int)
        let sourceMode = try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
        if sourceMode != mode {
            try #require(try source.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions == true)
            try #require(try target.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions == false)
            // Match actual native COPY output so a mode mismatch cannot mask the investigation.
            try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: source.path)
        }
        try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == mode)
        try await operations.undo(copied.undo)
        try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
        try #require(try Data(contentsOf: source) == original)
        return original
    }

    func prepareCompatibleDirectorySource() async throws -> Data {
        let manager = FileManager.default
        let original = Data("original source bytes".utf8)
        try manager.createDirectory(at: sourceTree, withIntermediateDirectories: false)
        try manager.createDirectory(at: sourceTree.appendingPathComponent("nested"), withIntermediateDirectories: false)
        try original.write(to: sourceTree.appendingPathComponent("nested/file.txt"))
        let copied = try await operations.transfer([sourceTree], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { _ in })
        try #require(copied.record.completed == 1 && copied.undo.count == 1)
        try #require(try Data(contentsOf: targetTree.appendingPathComponent("nested/file.txt")) == original)
        for relative in ["", "nested", "nested/file.txt"] {
            let source = relative.isEmpty ? sourceTree : sourceTree.appendingPathComponent(relative)
            let target = relative.isEmpty ? targetTree : targetTree.appendingPathComponent(relative)
            let mode = try #require(try manager.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int)
            let sourceMode = try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
            if sourceMode != mode {
                try #require(try source.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions == true)
                try #require(try target.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions == false)
                try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: source.path)
            }
            try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == mode)
        }
        try await operations.undo(copied.undo)
        try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
        return original
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil))
private func undoPreservesSourceChangedAfterRestoreCommit() async throws {
    let volume = try UndoSourceMutationVolumeFixture(); defer { volume.cleanup() }
    let original = try await volume.prepareCompatibleSource()
    let changed = Data("modified source bytes".utf8)
    try #require(changed != original && changed.count == original.count)
    let moved = try await volume.operations.transfer([volume.source], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(moved.record.completed == 1 && moved.undo.count == 1)
    let action = try #require(moved.undo.first)
    try #require(action.location == volume.target)
    guard case .move(let restored) = action.inverse else {
        Issue.record("The compatible forward MOVE must issue a move inverse.")
        return
    }
    try #require(restored == volume.source)
    let manager = FileManager.default
    try #require(!manager.fileExists(atPath: restored.path))
    try #require(try Data(contentsOf: action.location) == original)
    var identity = stat()
    try #require(lstat(action.location.path, &identity) == 0)
    let expectedDevice = identity.st_dev, expectedInode = identity.st_ino, expectedMode = identity.st_mode

    struct Mutation: Sendable {
        var attempts = 0
        var restoredOriginal = false
        var sourcePresent = false
        var written = false
        var identityRetained = false
        var modeRetained = false
        var failure: String?
    }
    let mutation = Mutex(Mutation())
    let operations = FileOperations(journal: nil, recycle: { _ in
        throw CocoaError(.featureUnsupported)
    }, postCommitMove: nil, postCommitUndoMove: { currentSource in
        let first = mutation.withLock {
            $0.attempts += 1
            return $0.attempts == 1
        }
        guard first else { return }
        do {
            let manager = FileManager.default
            try #require(currentSource == action.location && currentSource == volume.target)
            try #require(manager.fileExists(atPath: restored.path))
            let restoredOriginal = try Data(contentsOf: restored) == original
            let sourcePresent = manager.fileExists(atPath: currentSource.path)
            mutation.withLock {
                $0.restoredOriginal = restoredOriginal
                $0.sourcePresent = sourcePresent
            }
            try #require(restoredOriginal && sourcePresent)
            try #require(try Data(contentsOf: currentSource) == original)
            var before = stat()
            try #require(lstat(currentSource.path, &before) == 0)
            try #require(before.st_dev == expectedDevice && before.st_ino == expectedInode && before.st_mode == expectedMode)
            let writer = try FileHandle(forWritingTo: currentSource)
            defer { try? writer.close() }
            try writer.write(contentsOf: changed)
            try writer.synchronize()
            var after = stat()
            try #require(lstat(currentSource.path, &after) == 0)
            try #require(try Data(contentsOf: currentSource) == changed)
            mutation.withLock {
                $0.written = true
                $0.identityRetained = after.st_dev == before.st_dev && after.st_ino == before.st_ino
                $0.modeRetained = after.st_mode == before.st_mode
            }
        } catch {
            mutation.withLock { $0.failure = error.localizedDescription }
        }
    })
    var rejected = false
    do {
        try await operations.undo(moved.undo)
    } catch ExplorerError.changedSinceOperation {
        rejected = true
    }
    let observed = mutation.withLock { $0 }
    try #require(observed.attempts == 1, "The synchronous post-commit Undo hook must run; no timing fallback is permitted.")
    try #require(observed.restoredOriginal && observed.sourcePresent)
    try #require(observed.failure == nil && observed.written)
    try #require(observed.identityRetained && observed.modeRetained)
    #expect(rejected, "Undo must reject removal of its changed current source.")
    let retained = manager.fileExists(atPath: action.location.path)
    #expect(retained, "The changed current source must remain at its owned location.")
    if retained {
        #expect(try Data(contentsOf: action.location) == changed)
        var remaining = stat()
        try #require(lstat(action.location.path, &remaining) == 0)
        #expect(remaining.st_dev == expectedDevice && remaining.st_ino == expectedInode)
        #expect(remaining.st_mode == expectedMode)
    }
    #expect(try Data(contentsOf: restored) == original)
    #expect(try manager.contentsOfDirectory(atPath: volume.root.path) == [restored.lastPathComponent])
    #expect(try manager.contentsOfDirectory(atPath: volume.destination.path) == [action.location.lastPathComponent])
    #expect(try !manager.contentsOfDirectory(atPath: volume.root.path).contains { $0.hasPrefix(".mac-explorer-undo-") })
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil))
private func unchangedCompatibleCrossVolumeUndoRestoresOriginalWithoutHook() async throws {
    let volume = try UndoSourceMutationVolumeFixture(); defer { volume.cleanup() }
    let original = try await volume.prepareCompatibleSource()
    let moved = try await volume.operations.transfer([volume.source], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(moved.record.completed == 1 && moved.undo.count == 1)
    try #require(!FileManager.default.fileExists(atPath: volume.source.path))
    try #require(try Data(contentsOf: volume.target) == original)
    try await volume.operations.undo(moved.undo)
    #expect(try Data(contentsOf: volume.source) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.root.path) == [volume.source.lastPathComponent])
}

private struct UndoMutationHook: Sendable {
    var attempts = 0
    var failure: String?
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil))
private func undoPreservesSameBytesReplacementAfterRestoreCommit() async throws {
    let volume = try UndoSourceMutationVolumeFixture(); defer { volume.cleanup() }
    let original = try await volume.prepareCompatibleSource()
    let moved = try await volume.operations.transfer([volume.source], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(moved.record.completed == 1 && moved.undo.count == 1)
    let action = try #require(moved.undo.first)
    try #require(action.location == volume.target)
    guard case .move(let restored) = action.inverse else {
        Issue.record("The compatible forward MOVE must issue a move inverse.")
        return
    }
    try #require(restored == volume.source)
    let hook = Mutex(UndoMutationHook())
    let replacementInode = Mutex<ino_t?>(nil)
    let operations = FileOperations(journal: nil, recycle: { _ in
        throw CocoaError(.featureUnsupported)
    }, postCommitMove: nil, postCommitUndoMove: { currentSource in
        let first = hook.withLock { $0.attempts += 1; return $0.attempts == 1 }
        guard first else { return }
        do {
            try #require(currentSource == action.location)
            try #require(try Data(contentsOf: restored) == original)
            try #require(try Data(contentsOf: currentSource) == original)
            var before = stat(), replacement = stat()
            try #require(lstat(currentSource.path, &before) == 0)
            try original.write(to: volume.replacement)
            try #require(lstat(volume.replacement.path, &replacement) == 0)
            try #require(replacement.st_dev == before.st_dev && replacement.st_ino != before.st_ino)
            try #require(replacement.st_mode == before.st_mode)
            try #require(try Data(contentsOf: volume.replacement) == original)
            replacementInode.withLock { $0 = replacement.st_ino }
            try #require(rename(volume.replacement.path, currentSource.path) == 0)
            var after = stat()
            try #require(lstat(currentSource.path, &after) == 0)
            try #require(after.st_ino == replacement.st_ino && after.st_mode == before.st_mode)
            try #require(try Data(contentsOf: currentSource) == original)
        } catch {
            hook.withLock { $0.failure = error.localizedDescription }
        }
    })
    var rejected = false
    do { try await operations.undo(moved.undo) }
    catch ExplorerError.changedSinceOperation { rejected = true }
    let observed = hook.withLock { $0 }
    try #require(observed.attempts == 1 && observed.failure == nil)
    let expectedInode = try #require(replacementInode.withLock { $0 })
    #expect(rejected)
    var retained = stat()
    try #require(lstat(action.location.path, &retained) == 0)
    #expect(retained.st_ino == expectedInode)
    #expect(try Data(contentsOf: action.location) == original)
    #expect(try Data(contentsOf: restored) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.root.path) == [restored.lastPathComponent])
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path) == [action.location.lastPathComponent])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil))
private func undoRejectsLaterActionChangedAfterGroupPreflight() async throws {
    let volume = try UndoSourceMutationVolumeFixture(); defer { volume.cleanup() }
    let original = try await volume.prepareCompatibleSource()
    let changed = Data("modified source bytes".utf8)
    try #require(changed != original && changed.count == original.count)
    try FileManager.default.copyItem(at: volume.source, to: volume.secondSource)
    let moved = try await volume.operations.transfer([volume.source, volume.secondSource], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(moved.record.completed == 2 && moved.undo.count == 2)
    let first = moved.undo[1], later = moved.undo[0]
    guard case .move(let firstRestored) = first.inverse, case .move(let laterRestored) = later.inverse else {
        Issue.record("Both compatible forward MOVEs must issue move inverses.")
        return
    }
    try #require(Set([first.location, later.location]) == Set([volume.target, volume.secondTarget]))
    try #require(Set([firstRestored, laterRestored]) == Set([volume.source, volume.secondSource]))
    let hook = Mutex(UndoMutationHook())
    let operations = FileOperations(journal: nil, recycle: { _ in
        throw CocoaError(.featureUnsupported)
    }, postCommitMove: nil, postCommitUndoMove: { currentSource in
        let once = hook.withLock { $0.attempts += 1; return $0.attempts == 1 }
        guard once else { return }
        do {
            try #require(currentSource == first.location)
            try #require(try Data(contentsOf: firstRestored) == original)
            try #require(try Data(contentsOf: currentSource) == original)
            try #require(!FileManager.default.fileExists(atPath: laterRestored.path))
            try #require(try Data(contentsOf: later.location) == original)
            var before = stat(), after = stat()
            try #require(lstat(later.location.path, &before) == 0)
            let writer = try FileHandle(forWritingTo: later.location)
            defer { try? writer.close() }
            try writer.write(contentsOf: changed)
            try writer.synchronize()
            try #require(lstat(later.location.path, &after) == 0)
            try #require(after.st_dev == before.st_dev && after.st_ino == before.st_ino && after.st_mode == before.st_mode)
            try #require(try Data(contentsOf: later.location) == changed)
        } catch {
            hook.withLock { $0.failure = error.localizedDescription }
        }
    })
    var rejected = false
    do { try await operations.undo(moved.undo) }
    catch ExplorerError.changedSinceOperation { rejected = true }
    let observed = hook.withLock { $0 }
    try #require(observed.attempts == 1 && observed.failure == nil)
    #expect(rejected)
    #expect(!FileManager.default.fileExists(atPath: first.location.path))
    #expect(try Data(contentsOf: firstRestored) == original)
    #expect(!FileManager.default.fileExists(atPath: laterRestored.path))
    #expect(try Data(contentsOf: later.location) == changed)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.root.path) == [firstRestored.lastPathComponent])
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path) == [later.location.lastPathComponent])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil))
private func undoRejectsSourceChangedAfterStrictVerificationBeforeCommit() async throws {
    let volume = try UndoSourceMutationVolumeFixture(); defer { volume.cleanup() }
    let original = try await volume.prepareCompatibleSource()
    let changed = Data("modified source bytes".utf8)
    try #require(changed != original && changed.count == original.count)
    let moved = try await volume.operations.transfer([volume.source], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(moved.record.completed == 1 && moved.undo.count == 1)
    let action = try #require(moved.undo.first)
    try #require(action.location == volume.target)
    guard case .move(let restored) = action.inverse else {
        Issue.record("The compatible forward MOVE must issue a move inverse.")
        return
    }
    try #require(restored == volume.source)
    let hook = Mutex(UndoMutationHook())
    let operations = FileOperations(journal: nil, recycle: { _ in
        throw CocoaError(.featureUnsupported)
    }, postCommitMove: nil, preCommitUndoMove: { currentSource in
        let first = hook.withLock { $0.attempts += 1; return $0.attempts == 1 }
        guard first else { return }
        do {
            try #require(currentSource == action.location)
            try #require(!FileManager.default.fileExists(atPath: restored.path))
            let entries = try FileManager.default.contentsOfDirectory(at: volume.root, includingPropertiesForKeys: nil)
            let staging = try #require(entries.first)
            try #require(entries.count == 1 && staging.lastPathComponent.hasPrefix(".mac-explorer-undo-"))
            try #require(try Data(contentsOf: staging) == original)
            try #require(try Data(contentsOf: currentSource) == original)
            var before = stat(), after = stat()
            try #require(lstat(currentSource.path, &before) == 0)
            let writer = try FileHandle(forWritingTo: currentSource)
            defer { try? writer.close() }
            try writer.write(contentsOf: changed)
            try writer.synchronize()
            try #require(lstat(currentSource.path, &after) == 0)
            try #require(after.st_dev == before.st_dev && after.st_ino == before.st_ino && after.st_mode == before.st_mode)
            try #require(try Data(contentsOf: currentSource) == changed)
        } catch {
            hook.withLock { $0.failure = error.localizedDescription }
        }
    })
    var rejected = false
    do { try await operations.undo(moved.undo) }
    catch ExplorerError.changedSinceOperation { rejected = true }
    let observed = hook.withLock { $0 }
    try #require(observed.attempts == 1 && observed.failure == nil)
    #expect(rejected)
    #expect(!FileManager.default.fileExists(atPath: restored.path))
    #expect(try Data(contentsOf: action.location) == changed)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.root.path).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path) == [action.location.lastPathComponent])
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_UNDO_SOURCE_MUTATION_VOLUME"] != nil))
private func undoPreservesNestedSourceChangedAfterRestoreCommit() async throws {
    let volume = try UndoSourceMutationVolumeFixture(); defer { volume.cleanup() }
    let original = try await volume.prepareCompatibleDirectorySource()
    let changed = Data("modified source bytes".utf8)
    try #require(changed != original && changed.count == original.count)
    let moved = try await volume.operations.transfer([volume.sourceTree], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(moved.record.completed == 1 && moved.undo.count == 1)
    let action = try #require(moved.undo.first)
    try #require(action.location.path == volume.targetTree.path)
    guard case .move(let restored) = action.inverse else {
        Issue.record("The compatible forward MOVE must issue a move inverse.")
        return
    }
    try #require(restored.path == volume.sourceTree.path)
    let hook = Mutex(UndoMutationHook())
    let operations = FileOperations(journal: nil, recycle: { _ in
        throw CocoaError(.featureUnsupported)
    }, postCommitMove: nil, postCommitUndoMove: { currentSource in
        let first = hook.withLock { $0.attempts += 1; return $0.attempts == 1 }
        guard first else { return }
        do {
            try #require(currentSource == action.location)
            try #require(try Data(contentsOf: restored.appendingPathComponent("nested/file.txt")) == original)
            let nested = currentSource.appendingPathComponent("nested/file.txt")
            try #require(try Data(contentsOf: nested) == original)
            var before = stat(), after = stat()
            try #require(lstat(nested.path, &before) == 0)
            let writer = try FileHandle(forWritingTo: nested)
            defer { try? writer.close() }
            try writer.write(contentsOf: changed)
            try writer.synchronize()
            try #require(lstat(nested.path, &after) == 0)
            try #require(after.st_dev == before.st_dev && after.st_ino == before.st_ino && after.st_mode == before.st_mode)
            try #require(try Data(contentsOf: nested) == changed)
        } catch {
            hook.withLock { $0.failure = error.localizedDescription }
        }
    })
    var rejected = false
    do { try await operations.undo(moved.undo) }
    catch ExplorerError.changedSinceOperation { rejected = true }
    let observed = hook.withLock { $0 }
    try #require(observed.attempts == 1 && observed.failure == nil)
    #expect(rejected)
    #expect(try Data(contentsOf: action.location.appendingPathComponent("nested/file.txt")) == changed)
    #expect(try Data(contentsOf: restored.appendingPathComponent("nested/file.txt")) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.root.path) == [restored.lastPathComponent])
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path) == [action.location.lastPathComponent])
}
