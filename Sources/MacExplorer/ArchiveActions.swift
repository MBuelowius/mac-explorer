import AppKit
import ExplorerCore

@MainActor
extension ExplorerWindow {
    @objc func compressItems(_ sender: Any?) { archiveSelection(extract: false) }
    @objc func extractArchive(_ sender: Any?) { archiveSelection(extract: true) }

    private func archiveSelection(extract: Bool) {
        let sources = commandBrowser.selected.map(\.url)
        guard !sources.isEmpty, !application.isOperating, application.ejecting.isEmpty,
              let destination = commandLocation,
              !extract || (sources.count == 1 && sources[0].pathExtension.lowercased() == "zip") else { return }
        let application = application
        application.runOperation {
            let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorer-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: workspace) }
            var preparation = ArchiveOperations.preparationRecord(sources: sources, extracting: extract)
            application.updateOperation(preparation)
            let worker = Task.detached {
                if extract { return try ArchiveOperations.extract(sources[0], in: workspace) }
                return try ArchiveOperations.compress(sources, in: workspace)
            }
            let output: URL
            do {
                output = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
            } catch {
                for index in preparation.items.indices {
                    preparation.items[index].outcome = error is CancellationError ? .cancelled : .failed
                    preparation.items[index].message = error.localizedDescription
                }
                preparation.finished = Date()
                application.updateOperation(preparation)
                throw error
            }
            for index in preparation.items.indices { preparation.items[index].outcome = .completed }
            preparation.finished = Date()
            application.updateOperation(preparation)
            let result = try await application.operations.transfer([output], to: destination, mode: .copy,
                collision: { _, _ in .keepBoth }, progress: { record in await application.updateOperation(record) })
            if !result.undo.isEmpty { application.undoStack.append(result.undo) }
            application.updateOperation(result.record)
            if result.record.failed > 0 { application.showActivity(nil) }
        }
    }
}
