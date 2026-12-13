// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: StorageFile/StorageFolder and IFileOperation calls -> FileManager, run off the main actor.
enum FilesystemOperations {
    // Upstream FileOperationsHelpers.GetIncrementalName, returning the whole path.
    // macOS: Windows' shell names a same-folder copy "name - Copy"; here it gets " (2)" like any other collision.
    static func getIncrementalName(_ path: String) -> String {
        guard exists(path) else { return path }
        let ext = (path as NSString).pathExtension
        let stem = ext.isEmpty ? path : (path as NSString).deletingPathExtension
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var index = 2
        while exists("\(stem) (\(index))\(suffix)") { index += 1 }
        return "\(stem) (\(index))\(suffix)"
    }

    // ponytail: every collision keeps both items; FilesystemOperationDialog (replace/skip per item) comes with the dialogs milestone.
    @concurrent static func createAsync(_ path: String, _ itemType: FilesystemItemType) async throws -> String {
        let target = getIncrementalName(path)
        if itemType == .directory {
            try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: false)
        } else {
            try Data().write(to: URL(fileURLWithPath: target), options: .withoutOverwriting)
        }
        return target
    }

    @concurrent static func copyItemsAsync(_ source: [String], _ destination: [String]) async throws -> [String] {
        try zip(source, destination).map { source, destination in
            try checkNotSubfolder(source, destination)
            let target = getIncrementalName(destination)
            try FileManager.default.copyItem(atPath: source, toPath: target)
            return target
        }
    }

    @concurrent static func moveItemsAsync(_ source: [String], _ destination: [String]) async throws -> [String] {
        try zip(source, destination).map { source, destination in
            guard standardized(source) != standardized(destination) else { return source }
            try checkNotSubfolder(source, destination)
            let target = getIncrementalName(destination)
            try FileManager.default.moveItem(atPath: source, toPath: target)
            return target
        }
    }

    // Upstream renames with NameCollisionOption.FailIfExists; moveItem already throws when the name is taken,
    // and still allows a case-only rename on a case-insensitive volume.
    @concurrent static func renameAsync(_ source: String, _ newName: String) async throws {
        try FileManager.default.moveItem(
            atPath: source, toPath: ((source as NSString).deletingLastPathComponent as NSString).appendingPathComponent(newName))
    }

    @concurrent static func deleteItemsAsync(_ source: [String]) async throws {
        for path in source { try FileManager.default.removeItem(atPath: path) }
    }

    // A dangling symlink still occupies its name, so this must not follow links like fileExists(atPath:).
    private static func exists(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    private static func standardized(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }

    private static func checkNotSubfolder(_ source: String, _ destination: String) throws {
        let source = standardized(source)
        guard standardized(destination).hasPrefix(source + "/") else { return }
        let destinationName = ((destination as NSString).deletingLastPathComponent as NSString).lastPathComponent
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError, userInfo: [
            NSLocalizedDescriptionKey: "ErrorDialogThisActionCannotBeDone".getLocalizedResource(),
            NSLocalizedRecoverySuggestionErrorKey: "\("ErrorDialogTheDestinationFolder".getLocalizedResource()) (\(destinationName)) "
                + "\("ErrorDialogIsASubfolder".getLocalizedResource()) (\((source as NSString).lastPathComponent))"
        ])
    }
}
