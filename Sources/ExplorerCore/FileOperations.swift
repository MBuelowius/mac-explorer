import Foundation
import CryptoKit
import Darwin

struct TransferSourceVersion: Equatable {
    struct Metadata: Equatable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t
        let owner: uid_t
        let group: gid_t
        let links: nlink_t
        let size: off_t
        let flags: UInt32
        let generation: UInt32
        let birthSeconds: Int
        let birthNanoseconds: Int
        let modificationSeconds: Int
        let modificationNanoseconds: Int
        let changeSeconds: Int
        let changeNanoseconds: Int

        init(_ value: stat) {
            device = value.st_dev
            inode = value.st_ino
            mode = value.st_mode
            owner = value.st_uid
            group = value.st_gid
            links = value.st_nlink
            size = value.st_size
            flags = value.st_flags
            generation = value.st_gen
            birthSeconds = value.st_birthtimespec.tv_sec
            birthNanoseconds = value.st_birthtimespec.tv_nsec
            modificationSeconds = value.st_mtimespec.tv_sec
            modificationNanoseconds = value.st_mtimespec.tv_nsec
            changeSeconds = value.st_ctimespec.tv_sec
            changeNanoseconds = value.st_ctimespec.tv_nsec
        }
    }

    private struct Entry: Equatable {
        let name: Data
        let metadata: Metadata
        let link: Data?
    }
    private let entries: [Entry]

    static func capture(_ source: URL) throws -> Self {
        do {
            return try source.withUnsafeFileSystemRepresentation { pointer in
                guard let pointer else { throw ExplorerError.changedSinceOperation }
                var entries: [Entry] = []
                try walk(Array(UnsafeBufferPointer(start: pointer, count: strlen(pointer))), relative: [], entries: &entries)
                return Self(entries: entries)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ExplorerError.changedSinceOperation
        }
    }

    func validate(_ source: URL) throws {
        guard try Self.capture(source) == self else { throw ExplorerError.changedSinceOperation }
    }

    private static func metadata(_ path: [CChar]) throws -> Metadata {
        var value = stat()
        guard (path + [0]).withUnsafeBufferPointer({ lstat($0.baseAddress!, &value) }) == 0 else {
            throw ExplorerError.changedSinceOperation
        }
        return Metadata(value)
    }

    private static func walk(_ path: [CChar], relative: [UInt8], entries: inout [Entry]) throws {
        try Task.checkCancellation()
        let before = try metadata(path)
        var link: Data?
        if before.mode & mode_t(S_IFMT) == mode_t(S_IFLNK) {
            guard before.size >= 0, before.size < Int.max else { throw ExplorerError.changedSinceOperation }
            var bytes = [UInt8](repeating: 0, count: max(1024, Int(before.size) + 1))
            let count = (path + [0]).withUnsafeBufferPointer { pointer in
                bytes.withUnsafeMutableBytes { readlink(pointer.baseAddress!, $0.baseAddress!.assumingMemoryBound(to: CChar.self), $0.count) }
            }
            guard count >= 0, count < bytes.count else { throw ExplorerError.changedSinceOperation }
            link = Data(bytes.prefix(count))
        }
        entries.append(Entry(name: Data(relative), metadata: before, link: link))
        if before.mode & mode_t(S_IFMT) == mode_t(S_IFDIR) {
            let descriptor = (path + [0]).withUnsafeBufferPointer { open($0.baseAddress!, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
            guard descriptor >= 0 else { throw ExplorerError.changedSinceOperation }
            guard let directory = fdopendir(descriptor) else {
                close(descriptor)
                throw ExplorerError.changedSinceOperation
            }
            defer { closedir(directory) }
            var opened = stat()
            guard fstat(descriptor, &opened) == 0, Metadata(opened) == before else { throw ExplorerError.changedSinceOperation }
            var names: [[UInt8]] = []
            while true {
                try Task.checkCancellation()
                errno = 0
                guard let entry = readdir(directory) else {
                    guard errno == 0 else { throw ExplorerError.changedSinceOperation }
                    break
                }
                let length = Int(entry.pointee.d_namlen)
                let name = withUnsafeBytes(of: entry.pointee.d_name) { Array($0.prefix(length)) }
                if name != [46] && name != [46, 46] { names.append(name) }
            }
            for name in names.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                try walk(path + [47] + name.map { CChar(bitPattern: $0) },
                         relative: relative + (relative.isEmpty ? [] : [47]) + name, entries: &entries)
            }
            guard fstat(descriptor, &opened) == 0, Metadata(opened) == before else { throw ExplorerError.changedSinceOperation }
        }
        guard try metadata(path) == before else { throw ExplorerError.changedSinceOperation }
    }
}

public enum TransferMode: String, Codable, Sendable { case copy, move }
public enum CollisionChoice: Sendable { case keepBoth, skip, replace, cancel }
public enum ItemOutcome: String, Codable, Sendable { case running, completed, skipped, failed, cancelled }

public struct OperationItem: Codable, Sendable {
    public var source: URL
    public var destination: URL?
    public var staging: URL?
    public var displaced: URL?
    public var outcome: ItemOutcome
    public var message: String?
    public var tagMutation: TagMutationPayload? = nil
}

public struct TagMutationPayload: Codable, Sendable {
    public enum State: String, Codable, Sendable { case prepared, verified, issuedUnverified, finishedWithoutWrite, interrupted }
    public var state: State
    public var outcome: TagMutationOutcome?
    public var receipt: TagMutationReceipt?
}

public struct OperationRecord: Codable, Identifiable, Sendable {
    public let id: UUID
    public var title: String
    public var started: Date
    public var finished: Date?
    public var items: [OperationItem]
    public var transferProgress: TransferProgress? = nil
    public var completed: Int { items.filter { $0.outcome == .completed }.count }
    public var failed: Int { items.filter { $0.outcome == .failed }.count }
}

public struct UndoAction: Sendable {
    public let receiptID = UUID()
    enum Inverse: Sendable { case remove, move(URL), tags(TagMutationReceipt) }
    let location: URL
    let inverse: Inverse
    let fingerprint: String?
    public let title: String
    public var recordedLocation: URL { location }
    public var recordedMoveDestination: URL? {
        if case .move(let destination) = inverse { return destination }
        return nil
    }
    public var tagReceipt: TagMutationReceipt? {
        if case .tags(let receipt) = inverse { return receipt }
        return nil
    }
}

/// Indices refer to `originalActions`; only completed indices are in execution order.
public struct FileUndoReport: Sendable {
    public enum RejectionPhase: Sendable, Equatable { case preflight, execution }
    public let originalActions: [UndoAction]
    public let completedOriginalIndices: [Int]
    /// A started inverse may have committed changes even when no inverse completed.
    public let failedOrUncertainOriginalIndex: Int?
    /// Original order, excluding every inverse that started.
    public let unstartedOriginalIndices: [Int]
    public let rejectionPhase: RejectionPhase?
    public let originalError: (any Error)?
}

public struct OperationResult: Sendable {
    public let record: OperationRecord
    public let undo: [UndoAction]
    public var tagResults: [TagMutationResult]? = nil
    public var persistenceError: String? = nil
}

public struct TagUndoResult: Sendable {
    public let consumed: [UndoAction]
    public let remaining: [UndoAction]
    public let quarantined: [UndoAction]
    public let results: [TagMutationResult]
}

public actor FileOperations {
    private let manager = FileManager()
    private let journal: URL?
    private let recycle: @Sendable (URL) throws -> URL
    private let tagEngine: TagMutationEngine
    private let tagJournal: (@Sendable (OperationRecord) throws -> Void)?
    private let postCommitMove: (@Sendable (URL) -> Void)?
    private let preCommitUndoMove: (@Sendable (URL) -> Void)?
    private let postCommitUndoMove: (@Sendable (URL) -> Void)?
    private var busy = false
    public init(journal: URL? = nil, tagEngine: TagMutationEngine = .init(),
                recycle: @escaping @Sendable (URL) throws -> URL = { url in
        var result: NSURL?
        try FileManager().trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return result as URL
    }) {
        self.journal = journal
        self.recycle = recycle
        self.tagEngine = tagEngine
        self.tagJournal = nil
        self.postCommitMove = nil
        self.preCommitUndoMove = nil
        self.postCommitUndoMove = nil
    }

    init(journal: URL?, recycle: @escaping @Sendable (URL) throws -> URL,
         postCommitMove: (@Sendable (URL) -> Void)?,
         postCommitUndoMove: (@Sendable (URL) -> Void)? = nil,
         preCommitUndoMove: (@Sendable (URL) -> Void)? = nil) {
        self.journal = journal
        self.recycle = recycle
        self.tagEngine = .init()
        self.tagJournal = nil
        self.postCommitMove = postCommitMove
        self.preCommitUndoMove = preCommitUndoMove
        self.postCommitUndoMove = postCommitUndoMove
    }

    init(tagEngine: TagMutationEngine, tagJournal: @escaping @Sendable (OperationRecord) throws -> Void) {
        self.journal = nil
        self.recycle = { _ in throw CocoaError(.featureUnsupported) }
        self.tagEngine = tagEngine
        self.tagJournal = tagJournal
        self.postCommitMove = nil
        self.preCommitUndoMove = nil
        self.postCommitUndoMove = nil
    }

    public func previousRecords() throws -> [OperationRecord] {
        guard let journal, manager.fileExists(atPath: journal.path) else { return [] }
        return try JSONDecoder().decode([OperationRecord].self, from: Data(contentsOf: journal)).map { record in
            var record = record
            if record.finished == nil {
                for index in record.items.indices where record.items[index].outcome == .running {
                    record.items[index].outcome = .failed
                    record.items[index].message = "Interrupted. Inspect source, destination, and any staging location before retrying."
                    if record.items[index].tagMutation != nil {
                        record.items[index].tagMutation?.state = .interrupted
                        record.items[index].message = "Interrupted tag operation; write state is uncertain. Inspect before retrying."
                    }
                }
            }
            return record
        }
    }

    private func save(_ record: OperationRecord) throws {
        guard let journal else { return }
        var records = try previousRecords()
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        try manager.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(records.prefix(50))).write(to: journal, options: .atomic)
    }

    public static func validateName(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw ExplorerError.invalidName }
    }

    private func exists(_ url: URL) -> Bool { (try? manager.attributesOfItem(atPath: url.path)) != nil }

    private func uniqueDestination(_ requested: URL) -> URL {
        let ext = requested.pathExtension
        let stem = requested.deletingPathExtension().lastPathComponent
        var index = 2
        var result = requested
        while exists(result) {
            let name = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            result = requested.deletingLastPathComponent().appendingPathComponent(name)
            index += 1
        }
        return result
    }

    public func transfer(_ sources: [URL], to folder: URL, mode: TransferMode,
                         collision: @Sendable (URL, URL) async -> CollisionChoice,
                         progress: @Sendable (OperationRecord) async -> Void) async throws -> OperationResult {
        guard !busy else { throw ExplorerError.busy }
        busy = true
        defer { busy = false }
        guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw ExplorerError.notDirectory(folder.path) }
        var record = OperationRecord(id: UUID(), title: mode == .copy ? "Copy" : "Move", started: Date(), items:
            sources.map { OperationItem(source: $0, destination: folder.appendingPathComponent($0.lastPathComponent), outcome: .running) })
        var undo: [UndoAction] = []
        try save(record)
        await progress(record)
        for index in sources.indices {
            if Task.isCancelled {
                for pending in index..<sources.count { record.items[pending].outcome = .cancelled }
                break
            }
            let source = sources[index]
            var destination = folder.appendingPathComponent(source.lastPathComponent)
            var staging: URL?
            var displaced: URL?
            var committed = false
            do {
                let sourcePath = source.resolvingSymlinksInPath().standardizedFileURL.path
                let destinationPath = destination.resolvingSymlinksInPath().standardizedFileURL.path
                let entry = try FileEntry(url: source)
                if entry.isDirectory && (destinationPath.hasPrefix(sourcePath + "/")) { throw ExplorerError.insideSource }
                if exists(destination) {
                    let originalDestination = try Self.fingerprint(destination, identity: true)
                    switch await collision(source, destination) {
                    case .skip:
                        record.items[index].outcome = .skipped
                        try save(record)
                        await progress(record)
                        continue
                    case .cancel: throw CancellationError()
                    case .keepBoth: destination = uniqueDestination(destination)
                    case .replace:
                        guard sourcePath != destinationPath else { throw ExplorerError.sameLocation }
                        guard try Self.fingerprint(destination, identity: true) == originalDestination else { throw ExplorerError.changedSinceOperation }
                        displaced = folder.appendingPathComponent(".mac-explorer-replaced-\(UUID().uuidString)")
                    }
                }
                guard source.standardizedFileURL != destination.standardizedFileURL else { throw ExplorerError.sameLocation }
                try Task.checkCancellation()
                record.items[index].destination = destination
                record.items[index].displaced = displaced
                let sourceVolume = try source.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                let targetVolume = try folder.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                let atomicMove = mode == .move && sourceVolume != nil && sourceVolume == targetVolume
                let sourceVersion = mode == .move && !atomicMove ? try TransferSourceVersion.capture(source) : nil
                if !atomicMove {
                    let temporary = folder.appendingPathComponent(".mac-explorer-copy-\(UUID().uuidString)")
                    staging = temporary
                    record.items[index].staging = temporary
                    try save(record)
                    let baseline = record.transferProgress?.completedBytes ?? 0
                    try await NativeTransfer.copy(source, to: temporary) { update in
                        var update = update
                        update.completedBytes += baseline
                        update.totalBytes = sources.count == 1 ? update.totalBytes : nil
                        record.transferProgress = update
                        await progress(record)
                    }
                    try Task.checkCancellation()
                    record.transferProgress?.phase = "verifying"
                    await progress(record)
                    try Task.checkCancellation()
                    if mode == .move {
                        guard try await transferFingerprint(source, record: record, progress: progress) == transferFingerprint(temporary, record: record, progress: progress) else {
                            try sourceVersion?.validate(source)
                            throw try Self.transferVerificationError(at: temporary)
                        }
                    }
                }
                try save(record)
                try Task.checkCancellation()
                try sourceVersion?.validate(source)
                if let displaced { try manager.moveItem(at: destination, to: displaced) }
                do {
                    try manager.moveItem(at: atomicMove ? source : staging!, to: destination)
                    committed = true
                    record.items[index].staging = nil
                } catch {
                    if let displaced, exists(displaced) { try manager.moveItem(at: displaced, to: destination) }
                    throw error
                }
                if mode == .move && !atomicMove {
                    postCommitMove?(source)
                    do {
                        try sourceVersion?.validate(source)
                    } catch {
                        var retained = "Source removal stopped; inspect \(source.path). Committed destination retained at \(destination.path)."
                        if let displaced {
                            retained += " Previous destination retained at \(displaced.path)."
                        }
                        record.items[index].message = retained
                        throw error
                    }
                    try manager.removeItem(at: source)
                }
                record.items[index].staging = nil
                if let displaced {
                    var preserved = displaced
                    do {
                        let named = folder.appendingPathComponent("Previous \(destination.lastPathComponent) (\(UUID().uuidString))")
                        try manager.moveItem(at: displaced, to: named)
                        preserved = named
                        record.items[index].displaced = named
                        try save(record)
                        record.items[index].displaced = try recycle(named)
                    } catch {
                        record.items[index].message = "Previous destination preserved at \(preserved.path): \(error.localizedDescription)"
                    }
                } else {
                    do {
                        if record.transferProgress == nil { record.transferProgress = TransferProgress(completedBytes: 0) }
                        record.transferProgress?.phase = "verifying"
                        record.transferProgress?.currentPath = destination.path
                        // Once committed, finish the fingerprint so Stop cannot discard Undo.
                        undo.append(UndoAction(location: destination, inverse: mode == .copy ? .remove : .move(source),
                            fingerprint: try await transferFingerprint(destination, identity: true, record: record, progress: progress, cancellable: false), title: record.title))
                    } catch {
                        record.items[index].message = "Completed; Undo is unavailable: \(error.localizedDescription)"
                    }
                }
                record.items[index].outcome = .completed
            } catch {
                if let staging, !committed {
                    do {
                        if exists(staging) { try manager.removeItem(at: staging) }
                        record.items[index].staging = nil
                    }
                    catch { record.items[index].message = "Partial copy remains at \(staging.path): \(error.localizedDescription)" }
                }
                record.items[index].outcome = error is CancellationError ? .cancelled : .failed
                let detail = error.localizedDescription
                record.items[index].message = [record.items[index].message, detail].compactMap { $0 }.joined(separator: "\n")
                if error is CancellationError {
                    for pending in (index + 1)..<sources.count { record.items[pending].outcome = .cancelled }
                }
            }
            try save(record)
            await progress(record)
            if record.items[index].outcome == .cancelled { break }
        }
        record.finished = Date()
        try save(record)
        await progress(record)
        return OperationResult(record: record, undo: undo)
    }

    public func createFile(in parent: URL, name: String, contents: Data) throws -> UndoAction {
        guard !busy else { throw ExplorerError.busy }
        try Self.validateName(name)
        let destination = parent.appendingPathComponent(name)
        try contents.write(to: destination, options: .withoutOverwriting)
        return UndoAction(location: destination, inverse: .remove, fingerprint: try Self.fingerprint(destination, identity: true), title: "New File")
    }

    public func createFolder(in parent: URL, name: String) throws -> UndoAction {
        guard !busy else { throw ExplorerError.busy }
        try Self.validateName(name)
        let url = parent.appendingPathComponent(name)
        guard !exists(url) else { throw CocoaError(.fileWriteFileExists) }
        try manager.createDirectory(at: url, withIntermediateDirectories: false)
        return UndoAction(location: url, inverse: .remove, fingerprint: try Self.fingerprint(url, identity: true), title: "New Folder")
    }

    public func rename(_ source: URL, to name: String) throws -> UndoAction {
        guard !busy else { throw ExplorerError.busy }
        try Self.validateName(name)
        let destination = source.deletingLastPathComponent().appendingPathComponent(name)
        guard source != destination else { throw ExplorerError.sameLocation }
        if exists(destination) {
            let fromID = try FileEntry(url: source).id
            let toID = try FileEntry(url: destination).id
            guard fromID == toID else { throw CocoaError(.fileWriteFileExists) }
        }
        try movePreservingCase(from: source, to: destination)
        return UndoAction(location: destination, inverse: .move(source), fingerprint: try Self.fingerprint(destination, identity: true), title: "Rename")
    }

    private func movePreservingCase(from source: URL, to destination: URL) throws {
        if exists(destination), try FileEntry(url: source).id == FileEntry(url: destination).id {
            let staging = source.deletingLastPathComponent().appendingPathComponent(".mac-explorer-rename-\(UUID().uuidString)")
            try manager.moveItem(at: source, to: staging)
            do { try manager.moveItem(at: staging, to: destination) }
            catch {
                try manager.moveItem(at: staging, to: source)
                throw error
            }
        } else {
            try manager.moveItem(at: source, to: destination)
        }
    }

    public func trash(_ sources: [URL]) throws -> OperationResult {
        guard !busy else { throw ExplorerError.busy }
        var undo: [UndoAction] = []
        var record = OperationRecord(id: UUID(), title: "Move to Trash", started: Date(), items:
            sources.map { OperationItem(source: $0, outcome: .running) })
        try save(record)
        for index in sources.indices {
            do {
                let result = try recycle(sources[index])
                record.items[index].destination = result
                undo.append(UndoAction(location: result, inverse: .move(sources[index]), fingerprint: try Self.fingerprint(result, identity: true), title: "Move to Trash"))
                record.items[index].outcome = .completed
            } catch {
                record.items[index].outcome = .failed
                record.items[index].message = error.localizedDescription
            }
            try save(record)
        }
        record.finished = Date()
        try save(record)
        return OperationResult(record: record, undo: undo)
    }

    public func undo(_ actions: [UndoAction]) throws {
        let report = undoReporting(actions)
        if let error = report.originalError { throw error }
    }

    public func undoReporting(_ actions: [UndoAction]) -> FileUndoReport {
        var completed: [Int] = []
        var startedIndex: Int?
        do {
            guard !busy else { throw ExplorerError.busy }
            // Tag groups require the receipt-preserving async path, before any content fingerprint.
            guard !actions.contains(where: { if case .tags = $0.inverse { return true }; return false }) else {
                throw TagMutationFailure.mixedUndoGroup
            }
            // Validate the entire group before applying any inverse.
            for action in actions {
                guard try Self.fingerprint(action.location, identity: true) == action.fingerprint else { throw ExplorerError.changedSinceOperation }
                if case .move(let destination) = action.inverse, exists(destination),
                   try FileEntry(url: destination).id != FileEntry(url: action.location).id { throw CocoaError(.fileWriteFileExists) }
            }
            for index in actions.indices.reversed() {
                let action = actions[index]
                startedIndex = index
                switch action.inverse {
                case .remove:
                    let sourceVersion = try TransferSourceVersion.capture(action.location)
                    guard try Self.fingerprint(action.location, identity: true) == action.fingerprint else {
                        throw ExplorerError.changedSinceOperation
                    }
                    try sourceVersion.validate(action.location)
                    try manager.removeItem(at: action.location)
                case .move(let destination):
                    let sourceVolume = try action.location.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                    let targetVolume = try destination.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                    if sourceVolume != nil && sourceVolume == targetVolume {
                        guard try Self.fingerprint(action.location, identity: true) == action.fingerprint else {
                            throw ExplorerError.changedSinceOperation
                        }
                        try movePreservingCase(from: action.location, to: destination)
                    } else {
                        let sourceVersion = try TransferSourceVersion.capture(action.location)
                        let staging = destination.deletingLastPathComponent().appendingPathComponent(".mac-explorer-undo-\(UUID().uuidString)")
                        do {
                            try manager.copyItem(at: action.location, to: staging)
                            guard try Self.fingerprint(action.location) == Self.fingerprint(staging) else {
                                try sourceVersion.validate(action.location)
                                throw try Self.transferVerificationError(at: staging)
                            }
                            preCommitUndoMove?(action.location)
                            guard try Self.fingerprint(action.location, identity: true) == action.fingerprint else {
                                throw ExplorerError.changedSinceOperation
                            }
                            try sourceVersion.validate(action.location)
                            try manager.moveItem(at: staging, to: destination)
                        } catch {
                            if exists(staging) { try manager.removeItem(at: staging) }
                            throw error
                        }
                        postCommitUndoMove?(action.location)
                        guard try Self.fingerprint(action.location, identity: true) == action.fingerprint else {
                            throw ExplorerError.changedSinceOperation
                        }
                        try sourceVersion.validate(action.location)
                        try manager.removeItem(at: action.location)
                    }
                case .tags: throw TagMutationFailure.mixedUndoGroup
                }
                completed.append(index)
            }
            return FileUndoReport(originalActions: actions, completedOriginalIndices: completed,
                failedOrUncertainOriginalIndex: nil, unstartedOriginalIndices: [],
                rejectionPhase: nil, originalError: nil)
        } catch {
            return FileUndoReport(originalActions: actions, completedOriginalIndices: completed,
                failedOrUncertainOriginalIndex: startedIndex,
                unstartedOriginalIndices: startedIndex.map { Array(actions.indices.prefix($0)) } ?? Array(actions.indices),
                rejectionPhase: startedIndex == nil ? .preflight : .execution, originalError: error)
        }
    }

    private func saveTags(_ record: OperationRecord) throws {
        if let tagJournal { try tagJournal(record) }
        else { try save(record) }
    }

    public func mutateTags(_ changes: [TagChange], in scope: TagMutationScope,
                           isCancelled: @Sendable () -> Bool = { false }) async throws -> OperationResult {
        guard !busy else { throw ExplorerError.busy }
        busy = true
        defer { busy = false }
        var record = OperationRecord(id: UUID(), title: "Change Tags", started: Date(), items: changes.map {
            OperationItem(source: $0.snapshot.logicalURL, outcome: .running,
                tagMutation: TagMutationPayload(state: .prepared))
        })
        // A failed initial journal must prevent every write.
        try saveTags(record)
        var undo: [UndoAction] = []
        var results: [TagMutationResult] = []
        var persistenceError: String?
        var stopped = false
        for index in changes.indices {
            let result: TagMutationResult
            if stopped || Task.isCancelled || isCancelled() {
                result = TagMutationResult(outcome: .cancelledBeforeWrite, receipt: nil, message: "Not attempted.")
            } else {
                result = await tagEngine.apply(changes[index], in: scope, isCancelled: isCancelled)
            }
            results.append(result)
            let state: TagMutationPayload.State
            switch result.outcome {
            case .changed:
                record.items[index].outcome = .completed
                state = .verified
            case .unchanged:
                record.items[index].outcome = .skipped
                state = .finishedWithoutWrite
            case .cancelledBeforeWrite:
                record.items[index].outcome = .cancelled
                state = .finishedWithoutWrite
                stopped = true
            case .writeSucceededUnverified:
                record.items[index].outcome = .failed
                state = .issuedUnverified
            case .rejectedConflict, .failedBeforeWrite:
                record.items[index].outcome = .failed
                state = .finishedWithoutWrite
            }
            record.items[index].message = result.message
            record.items[index].tagMutation = TagMutationPayload(state: state, outcome: result.outcome, receipt: result.receipt)
            if let receipt = result.receipt {
                undo.append(UndoAction(location: receipt.snapshot.logicalURL, inverse: .tags(receipt), fingerprint: nil, title: "Change Tags"))
            }
            if persistenceError == nil {
                do { try saveTags(record) }
                catch { persistenceError = String(describing: error); stopped = true }
            }
        }
        record.finished = Date()
        if persistenceError == nil {
            do { try saveTags(record) }
            catch { persistenceError = String(describing: error) }
        }
        return OperationResult(record: record, undo: undo, tagResults: results, persistenceError: persistenceError)
    }

    public func undoTags(_ actions: [UndoAction],
                         isCancelled: @Sendable () -> Bool = { false }) async throws -> TagUndoResult {
        guard !busy else { throw ExplorerError.busy }
        guard actions.allSatisfy({ if case .tags = $0.inverse { return true }; return false }) else {
            throw TagMutationFailure.mixedUndoGroup
        }
        busy = true
        defer { busy = false }
        var consumed: [UndoAction] = []
        var remaining: [UndoAction] = []
        var quarantined: [UndoAction] = []
        var results: [TagMutationResult] = []
        var stopped = false
        for action in actions.reversed() {
            guard case .tags(let receipt) = action.inverse else { continue }
            if !receipt.verified {
                quarantined.append(action)
                results.append(TagMutationResult(outcome: .rejectedConflict, receipt: receipt,
                    message: "Unverified receipt requires inspection."))
                continue
            }
            let result: TagMutationResult
            if stopped {
                result = TagMutationResult(outcome: .cancelledBeforeWrite, receipt: nil, message: "Not attempted.")
            } else {
                result = await tagEngine.restore(receipt, isCancelled: isCancelled)
            }
            results.append(result)
            switch result.outcome {
            case .changed, .unchanged: consumed.append(action)
            case .writeSucceededUnverified:
                // The original inverse must never be automatically replayed after an issued restore.
                let uncertain = TagMutationReceipt(snapshot: receipt.snapshot, scope: receipt.scope,
                    expectedPoststate: receipt.expectedPoststate, verified: false)
                quarantined.append(UndoAction(location: action.location, inverse: .tags(uncertain),
                    fingerprint: nil, title: action.title))
            case .cancelledBeforeWrite:
                remaining.append(action)
                stopped = true
            default: remaining.append(action)
            }
        }
        return TagUndoResult(consumed: consumed, remaining: Array(remaining.reversed()),
            quarantined: Array(quarantined.reversed()), results: results)
    }

    nonisolated static func transferVerificationError(targetSupportsAccessPermissions: Bool?) -> ExplorerError {
        targetSupportsAccessPermissions == false
            ? .verificationFailedOnVolumeWithoutPOSIXPermissions
            : .changedSinceOperation
    }

    private nonisolated static func transferVerificationError(at staging: URL) throws -> ExplorerError {
        try Task.checkCancellation()
        let supportsAccessPermissions: Bool?
        do {
            supportsAccessPermissions = try staging.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions
        } catch let error as CancellationError {
            throw error
        } catch {
            // Diagnostic lookup failure must not replace the strict verification failure.
            supportsAccessPermissions = nil
        }
        try Task.checkCancellation()
        return transferVerificationError(targetSupportsAccessPermissions: supportsAccessPermissions)
    }

    private func transferFingerprint(_ url: URL, identity: Bool = false, record: OperationRecord,
                                     progress: @Sendable (OperationRecord) async -> Void,
                                     cancellable: Bool = true) async throws -> String {
        let stream = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let worker = Task.detached {
            defer { stream.continuation.finish() }
            return try Self.fingerprint(url, identity: identity, cancellable: cancellable) {
                stream.continuation.yield($0)
            }
        }
        return try await withTaskCancellationHandler {
            for await path in stream.stream {
                if cancellable && Task.isCancelled { worker.cancel() }
                var update = record
                if update.transferProgress == nil { update.transferProgress = TransferProgress(completedBytes: 0) }
                update.transferProgress?.phase = "verifying"
                update.transferProgress?.currentPath = path
                update.transferProgress?.bytesPerSecond = nil
                await progress(update)
            }
            return try await worker.value
        } onCancel: {
            if cancellable { worker.cancel() }
        }
    }

    private nonisolated static func fingerprint(_ url: URL, identity: Bool = false, cancellable: Bool = true,
                                                visited: (String) -> Void = { _ in }) throws -> String {
        let manager = FileManager()
        if cancellable { try Task.checkCancellation() }
        visited(url.path)
        let attributes = try manager.attributesOfItem(atPath: url.path)
        let type = attributes[.type] as? FileAttributeType
        var hash = SHA256()
        hash.update(data: Data("\(type?.rawValue ?? ""):\(attributes[.posixPermissions] ?? "")".utf8))
        if identity {
            hash.update(data: Data("\(attributes[.systemNumber] ?? ""):\(attributes[.systemFileNumber] ?? ""):\(attributes[.modificationDate] ?? ""):\(attributes[.creationDate] ?? "")".utf8))
            let length = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
            if length < 0 && errno != ENOTSUP { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            if length > 0 {
                var names = [UInt8](repeating: 0, count: length)
                let count = listxattr(url.path, &names, names.count, XATTR_NOFOLLOW)
                guard count >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                for name in names.prefix(count).split(separator: 0).map({ String(decoding: $0, as: UTF8.self) }).sorted() {
                    let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
                    guard size >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    var bytes = [UInt8](repeating: 0, count: size)
                    let read = getxattr(url.path, name, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
                    guard read >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    hash.update(data: Data(name.utf8))
                    hash.update(data: Data(bytes.prefix(read)))
                }
            }
        }
        if type == .typeSymbolicLink {
            hash.update(data: Data(try manager.destinationOfSymbolicLink(atPath: url.path).utf8))
        } else if type == .typeDirectory {
            for child in try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if cancellable { try Task.checkCancellation() }
                hash.update(data: Data("\(child.lastPathComponent):\(try Self.fingerprint(child, identity: identity, cancellable: cancellable, visited: visited))".utf8))
            }
        } else if type == .typeRegular {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
                if cancellable { try Task.checkCancellation() }
                visited(url.path)
                hash.update(data: data)
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
