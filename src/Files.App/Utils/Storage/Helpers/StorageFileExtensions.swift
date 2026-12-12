// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

enum StorageFileExtensions {
    // macOS: Windows drive roots and UNC share equality -> the filesystem volume resource identifier.
    @concurrent
    static func areItemsInSameDrive(_ itemPaths: [String], destinationPath: String) async throws -> Bool {
        try Task.checkCancellation()
        guard destinationPath.hasPrefix("/"),
              let volume = try URL(fileURLWithPath: destinationPath).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier else {
            return false
        }
        let identifier = volume as? NSObject
        guard let identifier else { return false }
        for path in itemPaths {
            try Task.checkCancellation()
            guard path.hasPrefix("/"),
                  let itemVolume = try URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject,
                  itemVolume == identifier else { return false }
        }
        return true
    }

    static func areItemsAlreadyInFolder(_ itemPaths: [String], destinationPath: String) -> Bool {
        let target = URL(fileURLWithPath: destinationPath).standardizedFileURL.path
        return itemPaths.allSatisfy { URL(fileURLWithPath: $0).standardizedFileURL.deletingLastPathComponent().path == target }
    }

    static func containsDestinationPath(_ itemPaths: [String], destinationPath: String) -> Bool {
        let target = URL(fileURLWithPath: destinationPath).standardizedFileURL.path
        return itemPaths.contains { URL(fileURLWithPath: $0).standardizedFileURL.path == target }
    }

    static func containsDestinationOrAncestor(_ itemPaths: [String], destinationPath: String) -> Bool {
        let target = URL(fileURLWithPath: destinationPath).standardizedFileURL.pathComponents
        return itemPaths.contains { target.starts(with: URL(fileURLWithPath: $0).standardizedFileURL.pathComponents) }
    }

    // macOS: Windows path and breadcrumb normalization -> absolute file URL path components.
    @MainActor
    static func getDirectoryPathComponents(_ value: String) -> [PathBoxItem] {
        guard value.hasPrefix("/") else { return [PathBoxItem(title: value)] }
        var path = URL(fileURLWithPath: "/", isDirectory: true)
        var items = [PathBoxItem(title: "/", path: "/")]
        for component in URL(fileURLWithPath: value).standardizedFileURL.pathComponents.dropFirst() {
            path.append(component: component, directoryHint: .isDirectory)
            items.append(PathBoxItem(title: component, path: path.path))
        }
        return items
    }

    @MainActor
    static func getDirectoryPathComponentsWithDisplayNameAsync(_ value: String) async throws -> [PathBoxItem] {
        var items = getDirectoryPathComponents(value)
        for index in items.indices {
            guard let path = items[index].path,
                  let folder = try? await SystemStorageFolder.fromPathAsync(path) else {
                try Task.checkCancellation()
                continue
            }
            items[index].title = folder.displayName
        }
        return items
    }
}
