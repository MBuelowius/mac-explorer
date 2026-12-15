// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared
import Foundation

// macOS: WindowsShellService reads the ShellNew registry keys -> every file in a Templates folder in the app's
// Application Support folder is an entry, named after the file and created as a copy of it.
@MainActor
final class AddItemService: IAddItemService {
    static var templatesDirectory: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "Refiles", directoryHint: .isDirectory)
            .appending(path: "Templates", directoryHint: .isDirectory)
    }

    private let directory: URL

    init(directory: URL = AddItemService.templatesDirectory) { self.directory = directory }

    func initializeAsync() async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func getEntries() -> [ShellNewEntry]? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        return files
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { file in
                var entry = ShellNewEntry()
                entry.name = file.deletingPathExtension().lastPathComponent
                entry.extension = file.pathExtension.isEmpty ? "" : ".\(file.pathExtension)"
                entry.template = file.path
                return entry
            }
    }
}
