import Darwin
import Foundation
import Synchronization
import Testing
@testable import ExplorerCore

// In-memory descriptors use nonexistent paths: successful tag snapshot/Undo
// cannot depend on filesystem contents, directory traversal, or the legacy fingerprint.
private let mutationRoot = URL(fileURLWithPath: "/tag-mutation-injected")

private func mutationStatus(_ inode: UInt64 = 1, type: UInt16 = UInt16(S_IFREG), links: UInt16 = 1) -> TagMutationIO.Status {
    .init(identity: .init(device: 1, inode: inode, type: type, birthSeconds: 10,
        birthNanoseconds: 20, generation: 1), links: links)
}

private final class MutationMemory: Sendable {
    struct State: Sendable {
        var raw: [URL: FileTags.RawAttribute] = [:]
        var statuses: [URL: TagMutationIO.Status] = [:]
        var locations: [URL: TagMetadataReadPolicy.Location] = [:]
        var physical: [URL: URL] = [:]
        var descriptors: [Int32: (URL, TagMutationIO.Status)] = [:]
        var nextFD: Int32 = 10
        var events: [String] = []
        var opens = 0
        var writes = 0
        var tagNameReads = 0
        var denied: Set<URL> = []
        var failedWrites: Set<URL> = []
        var failPostread = false
        var readFailure: Int32?
        var escapeAfterRead: URL?
        var replaceAfterWrite = false
        var cancelAfterWrite = false
        var cancelled = false
        var journals = 0
        var journalFailure: Int?
    }
    let state = Mutex(State())

    var policy: TagMetadataReadPolicy {
        TagMetadataReadPolicy(location: { url in
            self.state.withLock {
                $0.events.append("admit:\(url.path)")
                return $0.locations[url] ?? .init(isDirectory: url == mutationRoot, isLocalVolume: true,
                    isUbiquitous: false, isSymbolicLink: false)
            }
        }, physicalURL: { url in
            self.state.withLock { $0.physical[url] ?? url }
        }, tagNames: { _ in
            self.state.withLock { $0.tagNameReads += 1 }
            throw TagMutationFailure.unavailableMetadata
        })
    }

    var engine: TagMutationEngine {
        TagMutationEngine(policy: policy, io: engineIO)
    }

    var engineIO: TagMutationIO {
        TagMutationIO(open: { url in
            try self.state.withLock { state in
                state.opens += 1
                state.events.append("open:\(url.path)")
                if state.denied.contains(url) { throw POSIXError(.EACCES) }
                let fd = state.nextFD
                state.nextFD += 1
                state.descriptors[fd] = (url, state.statuses[url] ?? mutationStatus())
                return fd
            }
        }, close: { fd in
            self.state.withLock { _ = $0.descriptors.removeValue(forKey: fd) }
        }, status: { fd in
            self.state.withLock { $0.descriptors[fd]!.1 }
        }, pathStatus: { url in
            self.state.withLock { $0.statuses[url] ?? mutationStatus() }
        }, read: { fd in
            try self.state.withLock { state in
                if let code = state.readFailure { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
                if state.failPostread && state.writes > 0 { throw POSIXError(.EIO) }
                let url = state.descriptors[fd]!.0
                if let escape = state.escapeAfterRead { state.physical[url] = escape }
                return state.raw[url] ?? .absent
            }
        }, write: { fd, _, new in
            try self.state.withLock { state in
                let url = state.descriptors[fd]!.0
                state.events.append("write:\(url.path)")
                if state.failedWrites.contains(url) { throw POSIXError(.EACCES) }
                state.writes += 1
                state.raw[url] = new
                if state.replaceAfterWrite { state.statuses[url] = mutationStatus(99) }
                if state.cancelAfterWrite { state.cancelled = true }
            }
        })
    }

    func scope(excluding: [URL] = []) async throws -> TagMutationScope {
        try await engine.captureScope(roots: [mutationRoot], excludedRoots: excluding)
    }

    func snapshot(_ name: String, in scope: TagMutationScope) async throws -> FileTags.Snapshot {
        try await engine.snapshot(mutationRoot.appendingPathComponent(name), in: scope)
    }

    func operations() -> FileOperations {
        FileOperations(tagEngine: engine, tagJournal: { _ in
            try self.state.withLock {
                $0.journals += 1
                if $0.journals == $0.journalFailure { throw POSIXError(.ENOSPC) }
            }
        })
    }
}

@Test func tagAdmissionRejectsBeforeOpeningAnyDescriptor() async throws {
    let memory = MutationMemory()
    let excluded = mutationRoot.appendingPathComponent("excluded")
    let scope = try await memory.scope(excluding: [excluded])
    let missing = mutationRoot.appendingPathComponent("missing")
    let nonlocal = mutationRoot.appendingPathComponent("remote")
    let ubiquitous = mutationRoot.appendingPathComponent("ubiquitous")
    let leaf = mutationRoot.appendingPathComponent("leaf-link")
    let alias = mutationRoot.appendingPathComponent("alias/item")
    let escape = mutationRoot.appendingPathComponent("escape/item")
    memory.state.withLock {
        $0.locations[missing] = .init(isDirectory: false, isLocalVolume: nil, isUbiquitous: false, isSymbolicLink: false)
        $0.locations[nonlocal] = .init(isDirectory: false, isLocalVolume: false, isUbiquitous: false, isSymbolicLink: false)
        $0.locations[ubiquitous] = .init(isDirectory: false, isLocalVolume: true, isUbiquitous: true, isSymbolicLink: false)
        $0.locations[leaf] = .init(isDirectory: false, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: true)
        $0.physical[alias] = excluded.appendingPathComponent("item")
        $0.physical[escape] = URL(fileURLWithPath: "/outside/item")
    }
    let home = FileManager.default.homeDirectoryForCurrentUser
    let recognized = ["Library/CloudStorage/Provider/item", "Library/Mobile Documents/item", "Dropbox/item"].map {
        home.appendingPathComponent($0)
    }
    for url in [excluded.appendingPathComponent("item"), missing, nonlocal, ubiquitous, leaf, alias, escape] + recognized {
        await #expect(throws: (any Error).self) { _ = try await memory.engine.snapshot(url, in: scope) }
    }
    #expect(memory.state.withLock { $0.opens == 0 && $0.writes == 0 && $0.tagNameReads == 0 })
}

@Test func tagSnapshotPreservesLogicalAncestorAliasAndOrdersAdmissionBeforeOpen() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let logical = mutationRoot.appendingPathComponent("alias/item")
    memory.state.withLock { $0.physical[logical] = mutationRoot.appendingPathComponent("physical/item") }
    let snapshot = try await memory.engine.snapshot(logical, in: scope)
    #expect(snapshot.logicalURL == logical)
    #expect(snapshot.raw == .absent)
    let events = memory.state.withLock { $0.events }
    let admission = try #require(events.firstIndex(of: "admit:\(logical.path)"))
    let opened = try #require(events.firstIndex(of: "open:\(logical.path)"))
    #expect(admission < opened)
    #expect(memory.state.withLock { $0.tagNameReads == 0 && $0.descriptors.isEmpty })
}

@Test func tagRecognizedProviderPhysicalAliasRejectsDirectTargetsWithoutOpening() async throws {
    let memory = MutationMemory()
    let dropbox = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Dropbox", isDirectory: true)
    let physical = mutationRoot.appendingPathComponent("LocalSync", isDirectory: true)
    memory.state.withLock { $0.physical[dropbox] = physical }
    let scope = try await memory.scope()
    await #expect(throws: TagMutationFailure.self) {
        _ = try await memory.engine.snapshot(physical.appendingPathComponent("item"), in: scope)
    }
    #expect(memory.state.withLock { $0.opens == 0 && $0.writes == 0 && $0.tagNameReads == 0 })
}

@Test func tagRecognizedProviderRetargetIsRejectedBeforeApplyAndUndoOpen() async throws {
    let memory = MutationMemory()
    let dropbox = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Dropbox", isDirectory: true)
    let physical = mutationRoot.appendingPathComponent("LocalSync", isDirectory: true)
    let scope = try await memory.scope()
    let snapshot = try await memory.engine.snapshot(physical.appendingPathComponent("item"), in: scope)
    let opens = memory.state.withLock { $0.opens }
    memory.state.withLock { $0.physical[dropbox] = physical }
    let rejected = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("new")]), in: scope)
    #expect(rejected.outcome == .rejectedConflict)
    #expect(memory.state.withLock { $0.opens == opens && $0.writes == 0 })
    memory.state.withLock { $0.physical[dropbox] = dropbox }
    let changed = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("new")]), in: scope)
    let receipt = try #require(changed.receipt)
    let after = memory.state.withLock { $0.opens }
    memory.state.withLock { $0.physical[dropbox] = physical }
    let undone = await memory.engine.restore(receipt)
    #expect(undone.outcome == .rejectedConflict)
    #expect(memory.state.withLock { $0.opens == after && $0.writes == 1 && $0.tagNameReads == 0 })
}

@Test func tagRecognizedRootResolutionFailsClosedExceptForMissingLocations() async throws {
    let memory = MutationMemory()
    let known = mutationRoot.appendingPathComponent("KnownProvider", isDirectory: true)
    for code in [POSIXErrorCode.ENOENT, .ENOTDIR, .EACCES] {
        let base = memory.policy
        let policy = TagMetadataReadPolicy(location: base.location, physicalURL: { url in
            if url == known { throw POSIXError(code) }
            return try await base.physicalURL(url)
        }, tagNames: base.tagNames)
        let engine = TagMutationEngine(policy: policy, io: memory.engineIO, recognizedRoots: [known])
        if code == .EACCES {
            await #expect(throws: TagMutationFailure.self) { _ = try await engine.captureScope(roots: [mutationRoot], excludedRoots: []) }
        } else {
            _ = try await engine.captureScope(roots: [mutationRoot], excludedRoots: [])
        }
    }
    #expect(memory.state.withLock { $0.opens == 0 && $0.writes == 0 })
}

@Test func tagRecognizedCloudRootsAreExcludedEvenWithinAnAllowedHomeAnchor() async throws {
    let memory = MutationMemory()
    let home = FileManager.default.homeDirectoryForCurrentUser
    memory.state.withLock {
        $0.locations[home] = .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false)
    }
    let scope = try await memory.engine.captureScope(roots: [home], excludedRoots: [])
    for path in ["Library/CloudStorage/provider/item", "Library/Mobile Documents/item", "Dropbox/item"] {
        await #expect(throws: TagMutationFailure.self) {
            _ = try await memory.engine.snapshot(home.appendingPathComponent(path), in: scope)
        }
    }
    #expect(memory.state.withLock { $0.opens == 0 && $0.tagNameReads == 0 })
}

@Test func tagRawStateAndUndoPreserveOriginalBytesAndColorOrder() async throws {
    for original: FileTags.RawAttribute in [
        .absent,
        .present(try FileTags.encode([])),
        .present(try PropertyListSerialization.data(fromPropertyList: ["Blue\n4", "Red\n6", "Blue\n1"], format: .xml, options: 0))
    ] {
        let memory = MutationMemory()
        let scope = try await memory.scope()
        let url = mutationRoot.appendingPathComponent("item")
        memory.state.withLock { $0.raw[url] = original }
        let snapshot = try await memory.engine.snapshot(url, in: scope)
        #expect(snapshot.raw == original)
        if snapshot.tags.count == 3 { #expect(snapshot.tags == [FileTag("Blue", color: 4), FileTag("Red", color: 6), FileTag("Blue", color: 1)]) }
        let result = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag(" Green ", color: 2), FileTag("Green", color: 6)]), in: scope)
        #expect(result.outcome == .changed)
        let receipt = try #require(result.receipt)
        let restored = await memory.engine.restore(receipt)
        #expect(restored.outcome == .changed)
        #expect(memory.state.withLock { $0.raw[url] == original && $0.tagNameReads == 0 })
    }
}

@Test func tagMalformedAndInvalidReplacementFailWithoutWrite() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let url = mutationRoot.appendingPathComponent("item")
    memory.state.withLock { $0.raw[url] = .present(Data()) }
    await #expect(throws: (any Error).self) { _ = try await memory.engine.snapshot(url, in: scope) }
    memory.state.withLock { $0.raw[url] = .absent }
    let snapshot = try await memory.engine.snapshot(url, in: scope)
    for invalid in [FileTag("a\nb"), FileTag("a\0b"), FileTag(" "), FileTag("a", color: 8)] {
        let result = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [invalid]), in: scope)
        #expect(result.outcome == .failedBeforeWrite)
    }
    #expect(memory.state.withLock { $0.writes == 0 })
}

@Test func tagIdentityLinksOwned000OpenFailureAndFinalVerificationAreGuarded() async throws {
    for mode in 0..<6 {
        let memory = MutationMemory()
        let scope = try await memory.scope()
        let snapshot = try await memory.snapshot("item", in: scope)
        memory.state.withLock {
            switch mode {
            case 0: $0.statuses[snapshot.logicalURL] = mutationStatus(2)
            case 1: $0.statuses[snapshot.logicalURL] = mutationStatus(links: 2)
            case 2: $0.statuses[snapshot.logicalURL] = mutationStatus(type: UInt16(S_IFLNK))
            case 3: $0.denied.insert(snapshot.logicalURL)
            case 4: $0.failPostread = true
            default: $0.replaceAfterWrite = true
            }
        }
        let result = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("new")]), in: scope)
        if mode >= 4 {
            #expect(result.outcome == .writeSucceededUnverified)
            #expect(result.receipt?.verified == false)
        } else {
            #expect(result.receipt == nil)
            #expect(memory.state.withLock { $0.writes == 0 })
            if mode == 3 {
                #expect(result.outcome == .failedBeforeWrite)
                #expect(memory.state.withLock { $0.opens == 2 })
            }
        }
    }
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let directory = mutationRoot.appendingPathComponent("directory")
    memory.state.withLock { $0.statuses[directory] = mutationStatus(type: UInt16(S_IFDIR), links: 8) }
    let snapshot = try await memory.engine.snapshot(directory, in: scope)
    let result = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("directory")]), in: scope)
    #expect(result.outcome == .changed)
}

@Test func tagCancellationBeforeFirstAndDuringWriteRetainsCompletedReceipt() async throws {
    for cancelInitially in [true, false] {
        let memory = MutationMemory()
        let scope = try await memory.scope()
        let first = try await memory.snapshot("first", in: scope)
        let second = try await memory.snapshot("second", in: scope)
        memory.state.withLock { $0.cancelled = cancelInitially; $0.cancelAfterWrite = true }
        let result = try await memory.operations().mutateTags([
            TagChange(snapshot: first, replacement: [FileTag("first")]),
            TagChange(snapshot: second, replacement: [FileTag("second")])
        ], in: scope, isCancelled: { memory.state.withLock { $0.cancelled } })
        #expect(result.tagResults?.map(\.outcome) == (cancelInitially ? [.cancelledBeforeWrite, .cancelledBeforeWrite] : [.changed, .cancelledBeforeWrite]))
        #expect(result.undo.count == (cancelInitially ? 0 : 1))
        #expect(memory.state.withLock { $0.writes == (cancelInitially ? 0 : 1) })
    }
}

@Test func tagJournalFailureBeforeWriteAndAfterWriteHaveDifferentReceipts() async throws {
    for failAt in [1, 2] {
        let memory = MutationMemory()
        let scope = try await memory.scope()
        let first = try await memory.snapshot("first", in: scope)
        let second = try await memory.snapshot("second", in: scope)
        memory.state.withLock { $0.journalFailure = failAt }
        let operations = memory.operations()
        let changes = [TagChange(snapshot: first, replacement: [FileTag("new")]), TagChange(snapshot: second, replacement: [])]
        if failAt == 1 {
            await #expect(throws: (any Error).self) { _ = try await operations.mutateTags(changes, in: scope) }
            #expect(memory.state.withLock { $0.writes == 0 })
        } else {
            let result = try await operations.mutateTags(changes, in: scope)
            #expect(result.persistenceError != nil)
            #expect(result.undo.count == 1)
            #expect(result.tagResults?.map(\.outcome) == [.changed, .cancelledBeforeWrite])
            let restored = try await operations.undoTags(result.undo)
            #expect(restored.consumed.count == 1)
        }
    }
}

@Test func tagPartialFailureUndoConflictsAndUnattemptedItemsRemainAvailable() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let one = try await memory.snapshot("one", in: scope)
    let two = try await memory.snapshot("two", in: scope)
    let three = try await memory.snapshot("three", in: scope)
    let snapshots = [one, two, three]
    memory.state.withLock { $0.failedWrites.insert(snapshots[1].logicalURL) }
    let operations = memory.operations()
    let result = try await operations.mutateTags(snapshots.map { TagChange(snapshot: $0, replacement: [FileTag("new")]) }, in: scope)
    #expect(result.tagResults?.map(\.outcome) == [.changed, .failedBeforeWrite, .changed])
    #expect(result.undo.count == 2)
    memory.state.withLock { $0.raw[snapshots[0].logicalURL] = .absent }
    let restored = try await operations.undoTags(result.undo)
    #expect(restored.consumed.count == 1)
    #expect(restored.remaining.count == 1)
    #expect(restored.quarantined.isEmpty)
    let cancelled = try await operations.undoTags(restored.remaining, isCancelled: { true })
    #expect(cancelled.remaining.count == 1)
    #expect(cancelled.consumed.isEmpty)
}

@Test func tagUndoChangedIdentityAndUnverifiedWritesNeverAutomaticallyReplay() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let snapshot = try await memory.snapshot("item", in: scope)
    let operations = memory.operations()
    let result = try await operations.mutateTags([TagChange(snapshot: snapshot, replacement: [FileTag("new")])], in: scope)
    memory.state.withLock { $0.statuses[snapshot.logicalURL] = mutationStatus(2) }
    let conflict = try await operations.undoTags(result.undo)
    #expect(conflict.remaining.count == 1)
    memory.state.withLock { $0.statuses[snapshot.logicalURL] = mutationStatus(); $0.replaceAfterWrite = true }
    let uncertain = try await operations.undoTags(result.undo)
    #expect(uncertain.quarantined.count == 1)
    #expect(uncertain.remaining.isEmpty)
    #expect(memory.state.withLock { $0.writes == 2 })
    let replay = try await operations.undoTags(uncertain.quarantined)
    #expect(replay.quarantined.count == 1)
    #expect(memory.state.withLock { $0.writes == 2 })
}

@Test func tagUnverifiedForwardReceiptIsQuarantinedAndLegacyEntryPointRejectsItBeforeFingerprint() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let snapshot = try await memory.snapshot("item", in: scope)
    memory.state.withLock { $0.failPostread = true }
    let operations = memory.operations()
    let result = try await operations.mutateTags([TagChange(snapshot: snapshot, replacement: [FileTag("new")])], in: scope)
    #expect(result.record.items[0].tagMutation?.state == .issuedUnverified)
    let undo = try await operations.undoTags(result.undo)
    #expect(undo.quarantined.count == 1)
    await #expect(throws: TagMutationFailure.self) { try await operations.undo(result.undo) }
    #expect(memory.state.withLock { $0.writes == 1 && $0.tagNameReads == 0 })
}

@Test func tagOptionalJournalPayloadDecodesLegacyItems() throws {
    let json = Data("{\"source\":\"file:///old/item\",\"outcome\":\"running\"}".utf8)
    let item = try JSONDecoder().decode(OperationItem.self, from: json)
    #expect(item.tagMutation == nil)
    #expect(item.outcome == .running)
    let record = OperationRecord(id: UUID(), title: "Copy", started: Date(), items: [item])
    let decoded = try JSONDecoder().decode(OperationRecord.self, from: JSONEncoder().encode(record))
    #expect(decoded.items[0].tagMutation == nil)
}

@Test func tagUnchangedAndUnavailableRawAttributeAreNeverReportedAsAbsent() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let url = mutationRoot.appendingPathComponent("item")
    let tags = [FileTag("Blue", color: 4)]
    let raw = try FileTags.encode(tags)
    memory.state.withLock { $0.raw[url] = .present(raw) }
    let snapshot = try await memory.engine.snapshot(url, in: scope)
    let unchanged = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: tags), in: scope)
    #expect(unchanged.outcome == .unchanged)
    #expect(unchanged.receipt == nil)
    for code in [ENOTSUP, EACCES, ERANGE] {
        memory.state.withLock { $0.readFailure = code }
        await #expect(throws: POSIXError.self) { _ = try await memory.engine.snapshot(url, in: scope) }
        let failure = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: []), in: scope)
        #expect(failure.outcome == .failedBeforeWrite)
        #expect(failure.receipt == nil)
    }
    #expect(memory.state.withLock { $0.writes == 0 })
}

@Test func tagScopeIsRecheckedBeforeApplyAndUndoWithoutOpeningExcludedTargets() async throws {
    let memory = MutationMemory()
    let excluded = mutationRoot.appendingPathComponent("excluded")
    let scope = try await memory.scope(excluding: [excluded])
    let snapshot = try await memory.snapshot("item", in: scope)
    let before = memory.state.withLock { $0.opens }
    memory.state.withLock { $0.physical[snapshot.logicalURL] = excluded.appendingPathComponent("item") }
    let rejected = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("new")]), in: scope)
    #expect(rejected.outcome == .rejectedConflict)
    #expect(memory.state.withLock { $0.opens == before && $0.writes == 0 })
    memory.state.withLock { $0.physical[snapshot.logicalURL] = snapshot.logicalURL }
    let changed = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("new")]), in: scope)
    let receipt = try #require(changed.receipt)
    let after = memory.state.withLock { $0.opens }
    memory.state.withLock {
        $0.locations[snapshot.logicalURL] = .init(isDirectory: false, isLocalVolume: nil, isUbiquitous: false, isSymbolicLink: false)
    }
    let undo = await memory.engine.restore(receipt)
    #expect(undo.outcome == .rejectedConflict)
    #expect(memory.state.withLock { $0.opens == after && $0.writes == 1 })
}

@Test func tagRawReadBoundsRetriesAndNeverTurnsInstabilityIntoAbsence() throws {
    #expect(try TagMutationIO.readAttribute { _, _ in throw POSIXError(.ENOATTR) } == .absent)
    #expect(try TagMutationIO.readAttribute { _, _ in 0 } == .present(Data()))
    for code in [POSIXErrorCode.ENOTSUP, .EACCES] {
        #expect(throws: POSIXError.self) {
            _ = try TagMutationIO.readAttribute { _, _ in throw POSIXError(code) }
        }
    }
    var calls = 0
    #expect(throws: TagMutationFailure.self) {
        _ = try TagMutationIO.readAttribute { buffer, _ in
            calls += 1
            if buffer == nil { return 1 }
            throw POSIXError(.ERANGE)
        }
    }
    #expect(calls == 6)
    calls = 0
    #expect(throws: TagMutationFailure.self) {
        _ = try TagMutationIO.readAttribute { buffer, _ in
            calls += 1
            if calls == 1 { return 1 }
            if buffer != nil { throw POSIXError(.ERANGE) }
            throw POSIXError(.ENOATTR)
        }
    }
    #expect(calls == 3)
    #expect(throws: TagMutationFailure.self) {
        _ = try TagMutationIO.readAttribute { _, _ in TagMutationIO.maximumBytes + 1 }
    }
}

@Test func tagFinalAdmissionAndCancellationChecksPreventWritesAfterPreflight() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let snapshot = try await memory.snapshot("item", in: scope)
    let change = TagChange(snapshot: snapshot, replacement: [FileTag("new")])
    memory.state.withLock { $0.escapeAfterRead = URL(fileURLWithPath: "/outside/item") }
    let escaped = await memory.engine.apply(change, in: scope)
    #expect(escaped.outcome == .rejectedConflict)
    memory.state.withLock { $0.escapeAfterRead = nil; $0.physical[snapshot.logicalURL] = snapshot.logicalURL }
    let checks = Mutex(0)
    let cancelled = await memory.engine.apply(change, in: scope, isCancelled: {
        checks.withLock { $0 += 1; return $0 >= 3 }
    })
    #expect(cancelled.outcome == .cancelledBeforeWrite)
    #expect(memory.state.withLock { $0.writes == 0 })
}

@Test func tagForwardPrestateConflictNeverOverwritesACompetingTagWrite() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let snapshot = try await memory.snapshot("item", in: scope)
    let competing = FileTags.RawAttribute.present(try FileTags.encode([FileTag("competing")]))
    memory.state.withLock { $0.raw[snapshot.logicalURL] = competing }
    let result = await memory.engine.apply(TagChange(snapshot: snapshot, replacement: [FileTag("requested")]), in: scope)
    #expect(result.outcome == .rejectedConflict)
    #expect(memory.state.withLock { $0.raw[snapshot.logicalURL] == competing && $0.writes == 0 })
}

// These cache-only fixtures are created solely when the manager runs the tests.
@Test func tagInterruptedJournalIsUncertainWhileLegacyInterruptionRemainsUnchanged() async throws {
    let manager = FileManager()
    let root = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TagMutationTests-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    let journal = root.appendingPathComponent("journal.json")
    let old = OperationItem(source: root.appendingPathComponent("old"), staging: root.appendingPathComponent("staging"), outcome: .running)
    let tag = OperationItem(source: root.appendingPathComponent("tag"), outcome: .running,
        tagMutation: TagMutationPayload(state: .prepared))
    let record = OperationRecord(id: UUID(), title: "Interrupted", started: Date(), items: [old, tag])
    try JSONEncoder().encode([record]).write(to: journal)
    let records = try await FileOperations(journal: journal).previousRecords()
    #expect(records[0].items[0].message == "Interrupted. Inspect source, destination, and any staging location before retrying.")
    #expect(records[0].items[0].staging == old.staging)
    #expect(records[0].items[0].tagMutation == nil)
    #expect(records[0].items[1].outcome == .failed)
    #expect(records[0].items[1].tagMutation?.state == .interrupted)
    #expect(records[0].items[1].message?.contains("uncertain") == true)
}

@Test func tagIntegrationPreservesLegacyRemoveAndMoveUndo() async throws {
    let manager = FileManager()
    let root = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TagMutationLegacyTests-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    let operations = FileOperations()
    let contents = Data("legacy".utf8)
    let remove = try await operations.createFile(in: root, name: "original", contents: contents)
    let original = root.appendingPathComponent("original")
    let move = try await operations.rename(original, to: "renamed")
    try await operations.undo([move])
    #expect(try Data(contentsOf: original) == contents)
    try await operations.undo([remove])
    #expect(!manager.fileExists(atPath: original.path))
}

@Test func tagNativeDescriptorRoundTripRestoresFileAbsenceAndDirectoryBytes() async throws {
    let manager = FileManager()
    let root = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TagMutationNative-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        do { try manager.removeItem(at: root) }
        catch { Issue.record(error) }
    }
    let file = root.appendingPathComponent("File.txt")
    try Data([65]).write(to: file)
    let folder = root.appendingPathComponent("Folder", isDirectory: true)
    try manager.createDirectory(at: folder, withIntermediateDirectories: false)
    let original = try PropertyListSerialization.data(fromPropertyList: ["Review\n4", "Work\n6"],
        format: .xml, options: 0)
    let written = original.withUnsafeBytes {
        setxattr(folder.path, FileTags.attribute, $0.baseAddress, original.count, 0, XATTR_NOFOLLOW)
    }
    guard written == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    let engine = TagMutationEngine(policy: .native, io: .native, recognizedRoots: [])
    let scope = try await engine.captureScope(roots: [root], excludedRoots: [])
    let fileBefore = try await engine.snapshot(file, in: scope)
    let folderBefore = try await engine.snapshot(folder, in: scope)
    #expect(fileBefore.raw == .absent)
    #expect(folderBefore.raw == .present(original))
    #expect(folderBefore.tags == [FileTag("Review", color: 4), FileTag("Work", color: 6)])
    let replacement = [FileTag(#"Local, "quoted" 東京"#, color: 2)]
    let operations = FileOperations(journal: root.appendingPathComponent("journal.json"), tagEngine: engine)
    let result = try await operations.mutateTags([
        TagChange(snapshot: fileBefore, replacement: replacement),
        TagChange(snapshot: folderBefore, replacement: replacement)
    ], in: scope)
    #expect(result.tagResults?.map(\.outcome) == [.changed, .changed])
    #expect(result.undo.count == 2)
    #expect(result.undo.allSatisfy { $0.tagReceipt?.verified == true })
    #expect(result.persistenceError == nil)
    #expect(try await engine.snapshot(file, in: scope).tags == replacement)
    #expect(try await engine.snapshot(folder, in: scope).tags == replacement)
    let record = try #require(try await operations.previousRecords().first)
    #expect(record.completed == 2)
    #expect(record.items.allSatisfy { $0.tagMutation?.state == .verified })

    let undone = try await operations.undoTags(result.undo)
    #expect(undone.consumed.count == 2)
    #expect(undone.remaining.isEmpty)
    #expect(undone.quarantined.isEmpty)
    #expect(try await engine.snapshot(file, in: scope).raw == .absent)
    #expect(try await engine.snapshot(folder, in: scope).raw == .present(original))
}

@Test func tagNativeDescriptorRejectsReplacedFileAndLeafSymlink() async throws {
    let manager = FileManager()
    let root = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TagMutationNativeIdentity-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        do { try manager.removeItem(at: root) }
        catch { Issue.record(error) }
    }
    let file = root.appendingPathComponent("File.txt")
    try Data([65]).write(to: file)
    let engine = TagMutationEngine(policy: .native, io: .native, recognizedRoots: [])
    let scope = try await engine.captureScope(roots: [root], excludedRoots: [])
    let before = try await engine.snapshot(file, in: scope)
    try Data([66]).write(to: file, options: .atomic)
    let replacement = try await engine.snapshot(file, in: scope)
    #expect(replacement.identity != before.identity)
    let result = await engine.apply(TagChange(snapshot: before, replacement: [FileTag("Wrong item")]), in: scope)
    #expect(result.outcome == .rejectedConflict)
    #expect(result.receipt == nil)
    #expect(try await engine.snapshot(file, in: scope).raw == .absent)
    let link = root.appendingPathComponent("Link.txt")
    try manager.createSymbolicLink(at: link, withDestinationURL: file)
    await #expect(throws: TagMutationFailure.self) { _ = try await engine.snapshot(link, in: scope) }
    #expect(try await engine.snapshot(file, in: scope).raw == .absent)
}

@Test(arguments: [false, true])
func tagExactRemovalPreservesSurvivingStringsAndUndoBytes(_ xml: Bool) async throws {
    let memory = MutationMemory()
    let url = mutationRoot.appendingPathComponent("lossless")
    let values = ["Remove\n4", "  Keep, 東京  \n6", "Duplicate\n3", "Duplicate\n7", "Bare",
                  "Unfamiliar\nextra\n12", "remove\n2", "Remove \n5", "Remove\n7"]
    let original = try PropertyListSerialization.data(fromPropertyList: values, format: xml ? .xml : .binary, options: 0)
    memory.state.withLock { $0.raw[url] = .present(original) }
    let scope = try await memory.scope()
    let snapshot = try await memory.engine.snapshot(url, in: scope)
    let change = try #require(try TagChange.removing("Remove", from: snapshot))
    #expect(change.replacement == snapshot.tags.filter { $0.name != "Remove" })
    let operations = memory.operations()
    let result = try await operations.mutateTags([change], in: scope)
    #expect(result.tagResults?.map(\.outcome) == [.changed])
    #expect(result.undo.first?.tagReceipt?.verified == true)
    let changed = memory.state.withLock { $0.raw[url] }
    guard case .present(let data) = changed else { Issue.record("Missing removal attribute"); return }
    #expect(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String] == Array(values[1...7]))
    let undone = try await operations.undoTags(result.undo)
    #expect(undone.consumed.count == 1 && undone.remaining.isEmpty && undone.quarantined.isEmpty)
    #expect(memory.state.withLock { $0.raw[url] } == .present(original))
    #expect(memory.state.withLock { $0.writes == 2 && $0.tagNameReads == 0 && $0.descriptors.isEmpty })
}

@Test func tagExactRemovalAbsentOrNonmatchingNameCreatesNoMutation() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    for values in [Optional<[String]>.none, [" Remove \n4", "remove\n6"]] {
        let url = mutationRoot.appendingPathComponent("unchanged")
        let raw: FileTags.RawAttribute
        if let values { raw = .present(try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)) }
        else { raw = .absent }
        memory.state.withLock { $0.raw[url] = raw }
        let snapshot = try await memory.engine.snapshot(url, in: scope)
        let opens = memory.state.withLock { $0.opens }
        #expect(try TagChange.removing("Remove", from: snapshot) == nil)
        #expect(memory.state.withLock { $0.raw[url] == raw && $0.writes == 0 && $0.opens == opens })
    }
}

@Test func tagExactRemovalStillRejectsInterveningAttributeChanges() async throws {
    let memory = MutationMemory()
    let url = mutationRoot.appendingPathComponent("conflict")
    let original = try PropertyListSerialization.data(fromPropertyList: ["Remove\n4", " Keep \n6"], format: .xml, options: 0)
    let external = try PropertyListSerialization.data(fromPropertyList: ["External\n2"], format: .binary, options: 0)
    memory.state.withLock { $0.raw[url] = .present(original) }
    let scope = try await memory.scope()
    let snapshot = try await memory.engine.snapshot(url, in: scope)
    let change = try #require(try TagChange.removing("Remove", from: snapshot))
    memory.state.withLock { $0.raw[url] = .present(external) }
    let result = await memory.engine.apply(change, in: scope)
    #expect(result.outcome == .rejectedConflict && result.receipt == nil)
    #expect(memory.state.withLock { $0.writes == 0 && $0.raw[url] == .present(external) && $0.descriptors.isEmpty })
}

@Test func tagExactRemovalLeavesReplacementNormalizationUnchanged() async throws {
    let memory = MutationMemory()
    let scope = try await memory.scope()
    let snapshot = try await memory.snapshot("normalization", in: scope)
    let result = await memory.engine.apply(TagChange(snapshot: snapshot,
        replacement: [FileTag(" Keep ", color: 4), FileTag("Keep", color: 6)]), in: scope)
    #expect(result.outcome == .changed)
    #expect(try await memory.engine.snapshot(snapshot.logicalURL, in: scope).tags == [FileTag("Keep", color: 4)])
}

@Test func tagExactRemovalRejectsMalformedAndOversizedRawState() throws {
    let identity = mutationStatus().identity
    let malformed = FileTags.Snapshot(logicalURL: mutationRoot.appendingPathComponent("malformed"),
        identity: identity, raw: .present(Data([0, 1, 2])), tags: [])
    #expect(throws: (any Error).self) { _ = try TagChange.removing("Remove", from: malformed) }
    let oversized = FileTags.Snapshot(logicalURL: malformed.logicalURL, identity: identity,
        raw: .present(Data(count: TagMutationIO.maximumBytes + 1)), tags: [])
    #expect(throws: TagMutationFailure.oversizedAttribute) { _ = try TagChange.removing("Remove", from: oversized) }
}

@Test func tagExactRemovalNativeRoundTripKeepsDuplicateAndSpacedSurvivors() async throws {
    let manager = FileManager()
    let root = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TagRemovalNative-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer {
        do { try manager.removeItem(at: root) }
        catch { Issue.record(error) }
    }
    let file = root.appendingPathComponent("File.txt")
    try Data([65]).write(to: file)
    let values = ["Remove\n4", "  Keep, 東京  \n6", "Duplicate\n3", "Duplicate\n7"]
    let original = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    let written = original.withUnsafeBytes { setxattr(file.path, FileTags.attribute, $0.baseAddress, original.count, 0, XATTR_NOFOLLOW) }
    guard written == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let engine = TagMutationEngine(policy: .native, io: .native, recognizedRoots: [])
    let scope = try await engine.captureScope(roots: [root], excludedRoots: [])
    let snapshot = try await engine.snapshot(file, in: scope)
    let change = try #require(try TagChange.removing("Remove", from: snapshot))
    let operations = FileOperations(journal: root.appendingPathComponent("journal.json"), tagEngine: engine)
    let result = try await operations.mutateTags([change], in: scope)
    #expect(result.tagResults?.map(\.outcome) == [.changed])
    let after = try await engine.snapshot(file, in: scope)
    guard case .present(let data) = after.raw else { Issue.record("Missing native removal attribute"); return }
    #expect(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String] == Array(values.dropFirst()))
    let undone = try await operations.undoTags(result.undo)
    #expect(undone.consumed.count == 1 && undone.remaining.isEmpty && undone.quarantined.isEmpty)
    #expect(try await engine.snapshot(file, in: scope).raw == .present(original))
}
