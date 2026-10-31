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
    } catch {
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
