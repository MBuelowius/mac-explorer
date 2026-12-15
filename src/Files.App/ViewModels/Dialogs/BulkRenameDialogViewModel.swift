// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
final class BulkRenameDialogViewModel {
    private let content: any IContentPageContext

    var isNameValid: Bool { FilesystemHelpers.isValidForFilename(fileName) && !fileName.contains(".") }

    var showNameWarning: Bool { !fileName.isEmpty && !isNameValid }

    var fileName = ""

    init(content: any IContentPageContext = Ioc.default.getRequiredService(IContentPageContext.self)) {
        self.content = content
    }

    // macOS: a preview of the resulting names, which upstream's dialog does not show.
    var preview: [(old: String, new: String)] {
        let paths = content.selectedItems.compactMap(\.itemPath)
        let newPaths = isNameValid ? Self.getNewPaths(paths, fileName) : paths
        return zip(paths, newPaths).map { (($0 as NSString).lastPathComponent, ($1 as NSString).lastPathComponent) }
    }

    func commitRenameAsync() async {
        guard content.shellPage != nil else { return }
        let source = content.selectedItems.compactMap(\.itemPath)
        let destination = Self.getNewPaths(source, fileName)
        var renamed: [(String, String)] = []
        for (path, newPath) in zip(source, destination) where path != newPath {
            guard (try? await FilesystemOperations.renameAsync(path, (newPath as NSString).lastPathComponent)) != nil else { continue }
            renamed.append((path, newPath))
        }
        // macOS: registerHistory -> a rename entry for Undo; StorageHistoryOperations is not ported yet (#28).
        Ioc.default.getService(StorageHistoryWrapper.self)?.addHistory(StorageHistory(
            .rename, source: renamed.map { StorageHelpers.fromPathAndType($0.0, nil) },
            destination: renamed.map { StorageHelpers.fromPathAndType($0.1, nil) }))
        await content.shellPage?.refreshClick()
    }

    // Upstream renames each item with GenerateUniqueName in turn; the names are worked out up front so the preview
    // matches. Each folder's existing names are taken, except an item's own, compared case-insensitively.
    nonisolated static func getNewPaths(_ paths: [String], _ fileName: String) -> [String] {
        var takenNames: [String: Set<String>] = [:]
        return paths.map { path in
            let directory = (path as NSString).deletingLastPathComponent
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            let fileExtension = isDirectory.boolValue || (path as NSString).pathExtension.isEmpty ? "" : ".\((path as NSString).pathExtension)"
            var taken = takenNames[directory]
                ?? Set(((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).map { $0.lowercased() })
            let ownName = (path as NSString).lastPathComponent.lowercased()
            var candidate = fileName + fileExtension
            var index = 1
            while taken.contains(candidate.lowercased()), candidate.lowercased() != ownName {
                index += 1
                candidate = "\(fileName) (\(index))\(fileExtension)"
            }
            taken.insert(candidate.lowercased())
            takenNames[directory] = taken
            return (directory as NSString).appendingPathComponent(candidate)
        }
    }
}
