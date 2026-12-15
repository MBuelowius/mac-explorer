// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class FolderPreviewViewModel {
    private weak var infoPaneViewModel: InfoPaneViewModel?

    let item: ListedItem

    private(set) var thumbnail: NSImage?

    init(_ item: ListedItem, infoPaneViewModel: InfoPaneViewModel?) {
        self.item = item
        self.infoPaneViewModel = infoPaneViewModel
    }

    func loadAsync() async throws {
        guard let itemPath = item.itemPath else { throw CocoaError(.fileNoSuchFile) }
        let url = URL(fileURLWithPath: itemPath)
        let info = try url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])

        thumbnail = await BasePreviewModel.loadThumbnailAsync(itemPath)

        // If the selected item is the root of a drive or a cloud drive, the drive properties replace the ones below.
        if item.isDriveRoot || infoPaneViewModel?.selectedDriveItem != nil { return }

        // Counted with the rule the file list uses
        let settings = Ioc.default.getRequiredService(IFoldersSettingsService.self)
        let count = await Self.countItemsAsync(url, showHiddenItems: settings.showHiddenItems, showDotFiles: settings.showDotFiles)
        try Task.checkCancellation()

        var fileDetails = [
            BasePreviewModel.getFileProperty("PropertyDateModified", info.contentModificationDate),
            BasePreviewModel.getFileProperty("PropertyDateCreated", info.creationDate),
            BasePreviewModel.getFileProperty("PropertyParsingPath", itemPath)
        ]
        if let count {
            fileDetails.insert(BasePreviewModel.getFileProperty("PropertyItemCount", "\(count) \("Items".getLocalizedFormatResource(count))"), at: 0)
        }
        if let repository = Self.gitRepository(containing: url) {
            fileDetails.append(BasePreviewModel.getFileProperty("GitOriginRepositoryName", repository.origin))
            if let branch = repository.branch { fileDetails.append(BasePreviewModel.getFileProperty("GitCurrentBranch", branch)) }
        }
        item.fileDetails = fileDetails
    }

    // macOS: Windows hidden and system attributes -> the hidden flag and dot-file names the file list filters on.
    @concurrent
    private nonisolated static func countItemsAsync(_ url: URL, showHiddenItems: Bool, showDotFiles: Bool) async -> Int? {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isHiddenKey]) else { return nil }
        return entries.count { entry in
            let isDotFile = entry.lastPathComponent.hasPrefix(".")
            let isHidden = (try? entry.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true && !isDotFile
            return (!isHidden || showHiddenItems) && (!isDotFile || showDotFiles)
        }
    }

    // macOS: GitHelpers' LibGit2Sharp repository queries are not ported yet; the origin and HEAD come from the
    // repository's own config and HEAD files.
    nonisolated static func gitRepository(containing url: URL) -> (origin: String?, branch: String?)? {
        var directory = url.standardizedFileURL
        while true {
            let git = directory.appendingPathComponent(".git")
            if FileManager.default.fileExists(atPath: git.path) {
                let head = (try? String(contentsOf: git.appendingPathComponent("HEAD"), encoding: .utf8)) ?? ""
                let config = (try? String(contentsOf: git.appendingPathComponent("config"), encoding: .utf8)) ?? ""
                return (originRepositoryName(config: config), branchName(head: head))
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { return nil }
            directory = parent
        }
    }

    nonisolated static func branchName(head: String) -> String? {
        let ref = head.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ref.hasPrefix("ref: refs/heads/") else { return nil }
        return String(ref.dropFirst("ref: refs/heads/".count))
    }

    nonisolated static func originRepositoryName(config: String) -> String? {
        var inOrigin = false
        for line in config.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") { inOrigin = line == "[remote \"origin\"]" }
            guard inOrigin, line.hasPrefix("url") , let url = line.split(separator: "=", maxSplits: 1).last else { continue }
            let name = url.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == "/" || $0 == ":" }).last ?? ""
            return name.hasSuffix(".git") ? String(name.dropLast(4)) : String(name)
        }
        return nil
    }
}
