import Foundation
import CryptoKit
import Darwin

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
    enum Inverse: Sendable { case remove, move(URL) }
    let location: URL
    let inverse: Inverse
    let fingerprint: String
    public let title: String
}

public struct OperationResult: Sendable {
    public let record: OperationRecord
    public let undo: [UndoAction]
}

public actor FileOperations {
    private let manager = FileManager()
    private let journal: URL?
    private let recycle: @Sendable (URL) throws -> URL
    private var busy = false
    public init(journal: URL? = nil, recycle: @escaping @Sendable (URL) throws -> URL = { url in
        var result: NSURL?
        try FileManager().trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return result as URL
    }) {
        self.journal = journal
        self.recycle = recycle
    }

    public func previousRecords() throws -> [OperationRecord] {
        guard let journal, manager.fileExists(atPath: journal.path) else { return [] }
        return try JSONDecoder().decode([OperationRecord].self, from: Data(contentsOf: journal)).map { record in
            var record = record
            if record.finished == nil {
                for index in record.items.indices where record.items[index].outcome == .running {
                    record.items[index].outcome = .failed
                    record.items[index].message = "Interrupted. Inspect source, destination, and any staging location before retrying."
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
                        guard try await transferFingerprint(source, record: record, progress: progress) == transferFingerprint(temporary, record: record, progress: progress) else { throw ExplorerError.changedSinceOperation }
                    }
                }
                try save(record)
                try Task.checkCancellation()
                if let displaced { try manager.moveItem(at: destination, to: displaced) }
                do {
                    try manager.moveItem(at: atomicMove ? source : staging!, to: destination)
                    committed = true
                } catch {
                    if let displaced, exists(displaced) { try manager.moveItem(at: displaced, to: destination) }
                    throw error
                }
                if mode == .move && !atomicMove {
                    // The source is removed only after the staged copy has passed content verification.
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
        guard !busy else { throw ExplorerError.busy }
        // Validate the entire group before applying any inverse.
        for action in actions {
            guard try Self.fingerprint(action.location, identity: true) == action.fingerprint else { throw ExplorerError.changedSinceOperation }
            if case .move(let destination) = action.inverse, exists(destination),
               try FileEntry(url: destination).id != FileEntry(url: action.location).id { throw CocoaError(.fileWriteFileExists) }
        }
        for action in actions.reversed() {
            switch action.inverse {
            case .remove: try manager.removeItem(at: action.location)
            case .move(let destination):
                let sourceVolume = try action.location.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                let targetVolume = try destination.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
                if sourceVolume != nil && sourceVolume == targetVolume {
                    try movePreservingCase(from: action.location, to: destination)
                } else {
                    let staging = destination.deletingLastPathComponent().appendingPathComponent(".mac-explorer-undo-\(UUID().uuidString)")
                    do {
                        try manager.copyItem(at: action.location, to: staging)
                        guard try Self.fingerprint(action.location) == Self.fingerprint(staging) else { throw ExplorerError.changedSinceOperation }
                        try manager.moveItem(at: staging, to: destination)
                    } catch {
                        if exists(staging) { try manager.removeItem(at: staging) }
                        throw error
                    }
                    try manager.removeItem(at: action.location)
                }
            }
        }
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
