// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

struct SubfolderEntry: Sendable {
    let path: String
    let name: String
    let hasSubfolders: Bool
    let isHidden: Bool
}

enum FolderHelpers {
    // macOS: Win32 folder probes -> short-circuiting FileManager enumeration.
    static func checkForFilesFolders(_ path: String) async throws -> Bool {
        let folder = try await SystemStorageFolder.fromPathAsync(path)
        return try await folder.storageFolder.getStorablesAsync().first { _ in true } != nil
    }

    static func enumerateSubfolders(
        _ path: String, showHidden: Bool, showDot: Bool, limit: Int = 1000
    ) async throws -> [SubfolderEntry] {
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        let root = try await SystemStorageFolder.fromPathAsync(path)
        let folder = root.storageFolder
        var entries: [SubfolderEntry] = []
        for try await item in folder.getStorablesAsync(.folder) {
            guard let child = item as? MacOSFolder, matches(child, showHidden: showHidden, showDot: showDot) else { continue }
            let hasChildren: Bool
            do {
                hasChildren = try await child.getStorablesAsync(.folder).first {
                    matches($0, showHidden: showHidden, showDot: showDot)
                } != nil
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                hasChildren = false
            }
            entries.append(SubfolderEntry(path: child.id, name: child.displayName, hasSubfolders: hasChildren, isHidden: child.attributes.isHidden))
            if entries.count == limit { break }
        }
        try Task.checkCancellation()
        return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func matches(_ item: MacOSStorable, showHidden: Bool, showDot: Bool) -> Bool {
        !item.attributes.isPackage && (showHidden || !item.attributes.isHidden) && (showDot || !item.name.hasPrefix("."))
    }
}
