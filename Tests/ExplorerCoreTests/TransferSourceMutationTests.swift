import Foundation
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"] != nil))
func movePreservesSourceChangedDuringStagingVerification() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"])
    try #require(path.hasPrefix("/"))
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let manager = FileManager.default
    let destination = URL(fileURLWithPath: path)
        .appendingPathComponent("Fixture-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: destination, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: destination) }
    let source = try fixture.file("source.txt", contents: "original source bytes")
    let originalBytes = try Data(contentsOf: source)
    let changedBytes = Data("modified source bytes".utf8)
    try #require(originalBytes != changedBytes && originalBytes.count == changedBytes.count)
    let sourceValues = try source.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsAccessPermissionsKey])
    let targetValues = try destination.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsAccessPermissionsKey])
    let sourceVolume = try #require(sourceValues.volumeIdentifier as? NSObject)
    let targetVolume = try #require(targetValues.volumeIdentifier as? NSObject)
    try #require(sourceVolume != targetVolume)
    var fileSystem = statfs()
    try #require(statfs(source.path, &fileSystem) == 0)
    let sourceFormat = withUnsafeBytes(of: fileSystem.f_fstypename) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    try #require(sourceFormat == "apfs")
    let operations = try fixture.operations()
    let control = try await operations.transfer([source], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(control.record.completed == 1 && control.undo.count == 1)
    let controlTarget = destination.appendingPathComponent(source.lastPathComponent)
    try #require(try Data(contentsOf: controlTarget) == originalBytes)
    let presentedMode = try #require(try manager.attributesOfItem(atPath: controlTarget.path)[.posixPermissions] as? Int)
    let sourceMode = try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
    if sourceMode != presentedMode {
        try #require(sourceValues.volumeSupportsAccessPermissions == true)
        try #require(targetValues.volumeSupportsAccessPermissions == false)
        // Match the observed COPY mode so permission loss cannot mask the content mutation.
        try manager.setAttributes([.posixPermissions: presentedMode], ofItemAtPath: source.path)
    }
    try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == presentedMode)
    try await operations.undo(control.undo)
    try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
    try #require(try Data(contentsOf: source) == originalBytes)

    struct Mutation: Sendable {
        var attempted = false
        var written = false
        var modeAfterWrite: Int?
        var failure: String?
    }
    let mutation = Mutex(Mutation())
    let result = try await operations.transfer([source], to: destination, mode: .move,
        collision: { _, _ in .skip }, progress: { record in
            guard let update = record.transferProgress, update.phase == "verifying",
                  let currentPath = update.currentPath else { return }
            let current = URL(fileURLWithPath: currentPath).standardizedFileURL
            guard current.deletingLastPathComponent() == destination.standardizedFileURL,
                  current.lastPathComponent.hasPrefix(".mac-explorer-copy-"),
                  record.items.first?.staging?.standardizedFileURL == current else { return }
            let shouldMutate = mutation.withLock {
                guard !$0.attempted else { return false }
                $0.attempted = true
                return true
            }
            guard shouldMutate else { return }
            // Source fingerprinting has returned before this staging fingerprint callback is awaited.
            do {
                let writer = try FileHandle(forWritingTo: source)
                defer { try? writer.close() }
                try writer.write(contentsOf: changedBytes)
                try writer.synchronize()
                let mode = try #require(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
                mutation.withLock {
                    $0.written = true
                    $0.modeAfterWrite = mode
                }
            } catch {
                mutation.withLock { $0.failure = error.localizedDescription }
            }
        })
    let observed = mutation.withLock { $0 }
    try #require(observed.attempted, "The staging fingerprint callback must run; no timing fallback is permitted.")
    try #require(observed.failure == nil)
    try #require(observed.written && observed.modeAfterWrite == presentedMode)
    try #require(result.record.items.count == 1)
    let item = try #require(result.record.items.first)
    #expect(item.outcome == .failed)
    #expect(result.record.completed == 0)
    #expect(result.undo.isEmpty)
    #expect(item.staging == nil)
    #expect(!manager.fileExists(atPath: destination.appendingPathComponent(source.lastPathComponent).path))
    let remaining = try manager.contentsOfDirectory(atPath: destination.path)
    #expect(!remaining.contains { $0.hasPrefix(".mac-explorer-copy-") })
    try #require(manager.fileExists(atPath: source.path), "A changed source must survive the MOVE attempt.")
    #expect(try Data(contentsOf: source) == changedBytes)
    #expect(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == presentedMode)
}

@Test func sourceVersionRejectsSameBytesAtDifferentInode() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source")
    let replacement = try fixture.file("replacement")
    let baseline = try TransferSourceVersion.capture(source)
    var original = stat()
    var replaced = stat()
    try #require(lstat(source.path, &original) == 0)
    try #require(lstat(replacement.path, &replaced) == 0)
    try #require(original.st_ino != replaced.st_ino)
    try #require(rename(replacement.path, source.path) == 0)
    #expect { try baseline.validate(source) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
}

@Test func sourceVersionRejectsMutationWithRestoredModificationTime() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source", contents: "original")
    let baseline = try TransferSourceVersion.capture(source)
    var original = stat()
    try #require(lstat(source.path, &original) == 0)
    let writer = try FileHandle(forWritingTo: source)
    defer { try? writer.close() }
    try writer.write(contentsOf: Data("modified".utf8))
    try writer.synchronize()
    var times = [original.st_atimespec, original.st_mtimespec]
    try #require(futimens(writer.fileDescriptor, &times) == 0)
    var changed = stat()
    try #require(lstat(source.path, &changed) == 0)
    try #require(changed.st_ino == original.st_ino && changed.st_size == original.st_size)
    try #require(changed.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec)
    try #require(changed.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec)
    try #require(changed.st_ctimespec.tv_sec != original.st_ctimespec.tv_sec ||
                 changed.st_ctimespec.tv_nsec != original.st_ctimespec.tv_nsec)
    #expect { try baseline.validate(source) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
}

@Test func sourceVersionComparesRawNanosecondsAndExcludesAccessTime() {
    var value = stat()
    value.st_mtimespec = timespec(tv_sec: 100, tv_nsec: 1)
    value.st_ctimespec = timespec(tv_sec: 100, tv_nsec: 1)
    let baseline = TransferSourceVersion.Metadata(value)
    value.st_atimespec = timespec(tv_sec: 200, tv_nsec: 999)
    #expect(TransferSourceVersion.Metadata(value) == baseline)
    value.st_mtimespec.tv_nsec = 2
    #expect(TransferSourceVersion.Metadata(value) != baseline)
    value.st_mtimespec.tv_nsec = 1
    value.st_ctimespec.tv_nsec = 2
    #expect(TransferSourceVersion.Metadata(value) != baseline)
}

@Test func sourceVersionIncludesDescendantsAndRelativeNames() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let root = try fixture.folder("tree/nested")
    let child = try fixture.file("tree/nested/child", contents: "original")
    let tree = root.deletingLastPathComponent()
    let baseline = try TransferSourceVersion.capture(tree)
    let writer = try FileHandle(forWritingTo: child)
    try writer.write(contentsOf: Data("modified".utf8))
    try writer.close()
    #expect { try baseline.validate(tree) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
    let afterWrite = try TransferSourceVersion.capture(tree)
    try FileManager.default.moveItem(at: child, to: root.appendingPathComponent("renamed"))
    #expect { try afterWrite.validate(tree) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
}

@Test func sourceVersionDoesNotWalkSymlinkTargetAndRejectsLinkReplacement() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let tree = try fixture.folder("tree")
    let target = try fixture.file("target", contents: "original")
    let link = tree.appendingPathComponent("link")
    let replacement = fixture.root.appendingPathComponent("replacement")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    let baseline = try TransferSourceVersion.capture(tree)
    let linkBaseline = try TransferSourceVersion.capture(link)
    try Data("modified".utf8).write(to: target)
    try baseline.validate(tree)
    try linkBaseline.validate(link)
    try FileManager.default.createSymbolicLink(at: replacement, withDestinationURL: target)
    var original = stat()
    var replaced = stat()
    try #require(lstat(link.path, &original) == 0 && lstat(replacement.path, &replaced) == 0)
    try #require(original.st_ino != replaced.st_ino)
    try #require(rename(replacement.path, link.path) == 0)
    #expect { try baseline.validate(tree) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
    #expect { try linkBaseline.validate(link) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
}

@Test func sourceVersionFailsClosedForMissingSource() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source")
    let baseline = try TransferSourceVersion.capture(source)
    try FileManager.default.removeItem(at: source)
    #expect { try baseline.validate(source) } throws: { error in
        if case ExplorerError.changedSinceOperation = error { return true }
        return false
    }
}

@Test func sourceVersionHonorsCancellation() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source")
    let baseline = try TransferSourceVersion.capture(source)
    await Task {
        withUnsafeCurrentTask { $0?.cancel() }
        #expect(throws: CancellationError.self) { try baseline.validate(source) }
    }.value
}

private struct SourceMutationVolumeFixture: Sendable {
    let fixture: Fixture
    let destination: URL
    let operations: FileOperations

    init() throws {
        let path = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"])
        try #require(path.hasPrefix("/"))
        fixture = try Fixture()
        destination = URL(fileURLWithPath: path).appendingPathComponent("Fixture-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        } catch {
            fixture.cleanup()
            throw error
        }
        do {
            let sourceID = try #require(try fixture.root.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            let targetID = try #require(try destination.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
            try #require(sourceID != targetID)
            var fileSystem = statfs()
            try #require(statfs(fixture.root.path, &fileSystem) == 0)
            let format = withUnsafeBytes(of: fileSystem.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            try #require(format == "apfs")
            operations = try fixture.operations()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            fixture.cleanup()
            throw error
        }
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: destination)
        fixture.cleanup()
    }

    func source(_ name: String) async throws -> URL {
        let source = try fixture.file(name, contents: "original source bytes")
        let copied = try await operations.transfer([source], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { _ in })
        try #require(copied.record.completed == 1 && copied.undo.count == 1)
        let target = destination.appendingPathComponent(name)
        try #require(try Data(contentsOf: target) == Data(contentsOf: source))
        let mode = try #require(try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int)
        let original = try #require(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
        if original != mode {
            try #require(try source.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions == true)
            try #require(try target.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions == false)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: source.path)
        }
        try #require(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == mode)
        try await operations.undo(copied.undo)
        try #require(!FileManager.default.fileExists(atPath: target.path))
        return source
    }
}

private enum SourceMutationScenario: Sendable, Equatable { case replace, batch }

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"] != nil),
      arguments: [SourceMutationScenario.replace, .batch])
private func changedSourceRejectsReplaceAndAllowsBatchContinuation(_ scenario: SourceMutationScenario) async throws {
    let volume = try SourceMutationVolumeFixture(); defer { volume.cleanup() }
    let source = try await volume.source("source.txt")
    let target = volume.destination.appendingPathComponent(source.lastPathComponent)
    let originalDestination = Data("previous destination".utf8)
    var sources = [source]
    if scenario == .replace { try originalDestination.write(to: target) }
    if scenario == .batch { sources.append(try await volume.source("successful.txt")) }
    let changed = Data("modified source bytes".utf8)
    let sourceMode = try #require(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
    let hook = Mutex((attempted: false, written: false, failure: Optional<String>.none))
    let result = try await volume.operations.transfer(sources, to: volume.destination, mode: .move,
        collision: { _, _ in .replace }, progress: { record in
            guard record.transferProgress?.phase == "verifying",
                  let staging = record.items.first?.staging,
                  staging.deletingLastPathComponent() == volume.destination,
                  staging.lastPathComponent.hasPrefix(".mac-explorer-copy-"),
                  record.transferProgress?.currentPath == staging.path else { return }
            let first = hook.withLock { state in
                if state.attempted { return false }
                state.attempted = true
                return true
            }
            guard first else { return }
            do {
                let writer = try FileHandle(forWritingTo: source)
                defer { try? writer.close() }
                try writer.write(contentsOf: changed)
                try writer.synchronize()
                hook.withLock { $0.written = true }
            } catch { hook.withLock { $0.failure = error.localizedDescription } }
        })
    let observed = hook.withLock { $0 }
    try #require(observed.attempted, "The exact owned staging callback must run.")
    try #require(observed.written && observed.failure == nil)
    #expect(result.record.items[0].outcome == .failed)
    #expect(result.record.items[0].staging == nil)
    #expect(try Data(contentsOf: source) == changed)
    #expect(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == sourceMode)
    let names = try FileManager.default.contentsOfDirectory(atPath: volume.destination.path)
    #expect(!names.contains { $0.hasPrefix(".mac-explorer-copy-") || $0.hasPrefix(".mac-explorer-replaced-") })
    switch scenario {
    case .replace:
        #expect(try Data(contentsOf: target) == originalDestination)
        #expect(result.record.completed == 0 && result.undo.isEmpty)
    case .batch:
        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect(result.record.items[1].outcome == .completed)
        try #require(result.undo.count == 1)
        #expect(result.undo[0].location.lastPathComponent == "successful.txt")
        try await volume.operations.undo(result.undo)
        #expect(try Data(contentsOf: sources[1]) == Data("original source bytes".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path).isEmpty)
    }
}

private enum PostCommitSourceMutationScenario: Sendable, Equatable { case normal, replace, batch }

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"] != nil),
      arguments: [PostCommitSourceMutationScenario.normal, .replace, .batch])
private func movePreservesSourceChangedAfterCommit(_ scenario: PostCommitSourceMutationScenario) async throws {
    let volume = try SourceMutationVolumeFixture(); defer { volume.cleanup() }
    let source = try await volume.source("source.txt")
    let target = volume.destination.appendingPathComponent(source.lastPathComponent)
    let original = try Data(contentsOf: source)
    let changed = Data("modified source bytes".utf8)
    try #require(original != changed && original.count == changed.count)
    let sourceMode = try #require(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
    let oldDestination = Data("previous destination".utf8)
    var sources = [source]
    if scenario == .replace { try oldDestination.write(to: target) }
    if scenario == .batch { sources.append(try await volume.source("successful.txt")) }
    let journal = volume.fixture.root.appendingPathComponent("postcommit-journal.json")
    let trash = try volume.fixture.folder("Postcommit Trash")
    struct Mutation: Sendable {
        var attempts = 0
        var targetExisted = false
        var targetHadOriginalBytes = false
        var written = false
        var modeAfterWrite: Int?
        var failure: String?
    }
    let mutation = Mutex(Mutation())
    let recycled = Mutex([URL]())
    let operations = FileOperations(journal: journal, recycle: { url in
        recycled.withLock { $0.append(url) }
        let retained = trash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: retained)
        return retained
    }, postCommitMove: { callbackSource in
        guard callbackSource == source else { return }
        let first = mutation.withLock {
            $0.attempts += 1
            return $0.attempts == 1
        }
        guard first else { return }
        do {
            let targetExisted = FileManager.default.fileExists(atPath: target.path)
            let targetHadOriginalBytes = try Data(contentsOf: target) == original
            mutation.withLock {
                $0.targetExisted = targetExisted
                $0.targetHadOriginalBytes = targetHadOriginalBytes
            }
            guard targetExisted && targetHadOriginalBytes else {
                mutation.withLock { $0.failure = "The owned destination must contain the committed original before mutation." }
                return
            }
            let writer = try FileHandle(forWritingTo: callbackSource)
            defer { try? writer.close() }
            try writer.write(contentsOf: changed)
            try writer.synchronize()
            try writer.close()
            let mode = try FileManager.default.attributesOfItem(atPath: callbackSource.path)[.posixPermissions] as? Int
            mutation.withLock {
                $0.written = true
                $0.modeAfterWrite = mode
            }
        } catch {
            mutation.withLock { $0.failure = error.localizedDescription }
        }
    })
    let result = try await operations.transfer(sources, to: volume.destination, mode: .move,
        collision: { _, _ in .replace }, progress: { _ in })
    let observed = mutation.withLock { $0 }
    try #require(observed.attempts == 1)
    try #require(observed.targetExisted && observed.targetHadOriginalBytes)
    try #require(observed.failure == nil && observed.written && observed.modeAfterWrite == sourceMode)
    let records = try await operations.previousRecords()
    try #require(records.count == 1)
    let reloaded = try #require(records.first)
    #expect(reloaded.id == result.record.id)
    try #require(reloaded.finished != nil && result.record.finished != nil)
    for record in [result.record, reloaded] {
        try #require(record.items.count == sources.count)
        let item = record.items[0]
        #expect(item.outcome == .failed)
        #expect(record.failed == 1)
        #expect(item.staging == nil)
        #expect(item.source == source && item.destination == target)
        let message = try #require(item.message)
        #expect(message.contains("Source removal stopped; inspect \(source.path)."))
        #expect(message.contains("Committed destination retained at \(target.path)."))
        if scenario == .replace {
            let displaced = try #require(item.displaced)
            #expect(displaced.deletingLastPathComponent() == volume.destination)
            #expect(displaced.lastPathComponent.hasPrefix(".mac-explorer-replaced-"))
            #expect(try Data(contentsOf: displaced) == oldDestination)
            #expect(message.contains("Previous destination retained at \(displaced.path)."))
        } else {
            #expect(item.displaced == nil)
        }
    }
    #expect(reloaded.items[0].displaced == result.record.items[0].displaced)
    #expect(reloaded.items[0].message == result.record.items[0].message)
    #expect(try Data(contentsOf: source) == changed)
    #expect(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == sourceMode)
    #expect(try Data(contentsOf: target) == original)
    #expect(recycled.withLock { $0.isEmpty })
    #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)
    let names = try FileManager.default.contentsOfDirectory(atPath: volume.destination.path)
    #expect(!names.contains { $0.hasPrefix(".mac-explorer-copy-") || $0.hasPrefix("Previous ") })
    if scenario == .batch {
        #expect(result.record.completed == 1 && reloaded.completed == 1)
        #expect(result.record.items[1].outcome == .completed && reloaded.items[1].outcome == .completed)
        #expect(result.record.items[1].staging == nil && reloaded.items[1].staging == nil)
        try #require(result.undo.count == 1)
        #expect(result.undo[0].location == volume.destination.appendingPathComponent("successful.txt"))
        if case .move(let restoredSource) = result.undo[0].inverse {
            #expect(restoredSource == sources[1])
        } else {
            Issue.record("Only the successful next item's MOVE may have Undo.")
        }
        #expect(!FileManager.default.fileExists(atPath: sources[1].path))
        #expect(try Data(contentsOf: result.undo[0].location) == original)
        try await operations.undo(result.undo)
        #expect(try Data(contentsOf: sources[1]) == original)
        #expect(!FileManager.default.fileExists(atPath: result.undo[0].location.path))
        #expect(try Data(contentsOf: source) == changed)
        #expect(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == sourceMode)
        #expect(try Data(contentsOf: target) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path) == [target.lastPathComponent])
        #expect(mutation.withLock { $0.attempts == 1 })
    } else {
        #expect(result.record.completed == 0 && reloaded.completed == 0)
        #expect(result.undo.isEmpty)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"] != nil))
private func unchangedCrossVolumeMoveRetainsUndo() async throws {
    let volume = try SourceMutationVolumeFixture(); defer { volume.cleanup() }
    let source = try await volume.source("unchanged.txt")
    let original = try Data(contentsOf: source)
    let result = try await volume.operations.transfer([source], to: volume.destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(result.record.completed == 1 && result.undo.count == 1)
    #expect(!FileManager.default.fileExists(atPath: source.path))
    #expect(try Data(contentsOf: volume.destination.appendingPathComponent(source.lastPathComponent)) == original)
    try await volume.operations.undo(result.undo)
    #expect(try Data(contentsOf: source) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path).isEmpty)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"] != nil))
private func cancellationWaitsForStagingCallbackToDrain() async throws {
    let volume = try SourceMutationVolumeFixture(); defer { volume.cleanup() }
    let source = try await volume.source("cancel.txt")
    let events = AsyncStream<Bool>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    let state = Mutex((entered: false, drained: false, returned: false))
    let task = Task {
        defer {
            state.withLock { $0.returned = true }
            events.continuation.yield(false)
            events.continuation.finish()
        }
        return try await volume.operations.transfer([source], to: volume.destination, mode: .move,
            collision: { _, _ in .skip }, progress: { record in
                guard record.transferProgress?.phase == "verifying",
                      let staging = record.items.first?.staging,
                      staging.deletingLastPathComponent() == volume.destination,
                      staging.lastPathComponent.hasPrefix(".mac-explorer-copy-"),
                      record.transferProgress?.currentPath == staging.path else { return }
                let first = state.withLock { value in
                    if value.entered { return false }
                    value.entered = true
                    return true
                }
                guard first else { return }
                // A separate task keeps this gate suspended until the test explicitly releases it.
                let gate = Task.detached { for await _ in release.stream { break } }
                events.continuation.yield(true)
                await gate.value
                state.withLock { $0.drained = true }
            })
    }
    var iterator = events.stream.makeAsyncIterator()
    let entered = await iterator.next()
    guard entered == true else {
        _ = try await task.value
        Issue.record("The exact owned staging callback did not run.")
        return
    }
    task.cancel()
    #expect(!state.withLock { $0.returned })
    release.continuation.yield(())
    release.continuation.finish()
    let result = try await task.value
    #expect(state.withLock { $0.drained && $0.returned })
    #expect(result.record.items[0].outcome == .cancelled)
    #expect(result.record.items[0].staging == nil)
    #expect(result.undo.isEmpty)
    #expect(try Data(contentsOf: source) == Data("original source bytes".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: volume.destination.path).isEmpty)
}
