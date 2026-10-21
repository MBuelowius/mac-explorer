import Foundation

public struct BatchRenameChange: Sendable {
    public let source: URL
    public let name: String
    public var destination: URL { source.deletingLastPathComponent().appendingPathComponent(name) }
}

public enum BatchRename {
    public static func preview(_ sources: [URL], find: String, replacement: String, prefix: String, suffix: String) throws -> [BatchRenameChange] {
        let names = try FilesNativeCore.renamePlan(sources, find: find, replacement: replacement, prefix: prefix, suffix: suffix)
        let changes = zip(sources, names).map { BatchRenameChange(source: $0.0, name: $0.1) }
        try validate(changes)
        return changes
    }

    public static func validate(_ changes: [BatchRenameChange]) throws {
        var destinations = Set<String>()
        for change in changes {
            try FileOperations.validateName(change.name)
            let key = change.destination.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
            guard destinations.insert(key).inserted else { throw collision(change.name) }
            guard change.source.lastPathComponent != change.name else { continue }
            // Reject occupied targets, including other selected sources: no temporary rename cycles.
            let siblings = try FileManager.default.contentsOfDirectory(atPath: change.source.deletingLastPathComponent().path)
            if siblings.contains(where: { $0.precomposedStringWithCanonicalMapping.lowercased() == change.name.precomposedStringWithCanonicalMapping.lowercased() }) {
                throw collision(change.name)
            }
        }
    }

    public static func perform(_ changes: [BatchRenameChange], operations: FileOperations,
                               progress: @Sendable (OperationRecord) async -> Void) async throws -> OperationResult {
        try validate(changes)
        let pending = changes.filter { $0.source.lastPathComponent != $0.name }
        var record = OperationRecord(id: UUID(), title: "Batch Rename", started: Date(), items:
            pending.map { OperationItem(source: $0.source, destination: $0.destination, outcome: .running) })
        var undo: [UndoAction] = []
        await progress(record)
        for index in pending.indices {
            if Task.isCancelled {
                for remaining in index..<pending.count { record.items[remaining].outcome = .cancelled }
                break
            }
            do {
                undo.append(try await operations.rename(pending[index].source, to: pending[index].name))
                record.items[index].outcome = .completed
            } catch {
                record.items[index].outcome = .failed
                record.items[index].message = error.localizedDescription
                for remaining in (index + 1)..<pending.count { record.items[remaining].outcome = .skipped }
                break
            }
            await progress(record)
        }
        record.finished = Date()
        await progress(record)
        return OperationResult(record: record, undo: undo)
    }

    private static func collision(_ name: String) -> NSError {
        NSError(domain: "BatchRename", code: 1, userInfo: [NSLocalizedDescriptionKey: "The name ‘\(name)’ conflicts with another item. Choose a different name."])
    }
}
