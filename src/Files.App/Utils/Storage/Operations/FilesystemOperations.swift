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

    @concurrent static func createAsync(_ path: String, _ itemType: FilesystemItemType) async throws -> String {
        let target = getIncrementalName(path)
        if itemType == .directory {
            try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: false)
        } else {
            try Data().write(to: URL(fileURLWithPath: target), options: .withoutOverwriting)
        }
        return target
    }

    // Returns the paths written; skipped items have none. Without collisions every conflict keeps both items.
    @concurrent static func copyItemsAsync(_ source: [String], _ destination: [String],
                                           _ collisions: [FileNameConflictResolveOptionType]? = nil) async throws -> [String] {
        try transfer(source, destination, collisions, move: false)
    }

    @concurrent static func moveItemsAsync(_ source: [String], _ destination: [String],
                                           _ collisions: [FileNameConflictResolveOptionType]? = nil) async throws -> [String] {
        try transfer(source, destination, collisions, move: true)
    }

    private static func transfer(_ source: [String], _ destination: [String], _ collisions: [FileNameConflictResolveOptionType]?,
                                 move: Bool) throws -> [String] {
        try zip(source, destination).enumerated().compactMap { index, pair in
            let (source, destination) = pair
            let collision = collisions?[index] ?? .generateNewName
            if collision == .skip { return nil }
            if move, standardized(source) == standardized(destination) { return source }
            try checkNotSubfolder(source, destination)
            if collision == .replaceExisting, exists(destination), standardized(source) != standardized(destination) {
                try replace(source, destination, move: move)
                return destination
            }
            let target = getIncrementalName(destination)
            if move { try FileManager.default.moveItem(atPath: source, toPath: target) }
            else { try FileManager.default.copyItem(atPath: source, toPath: target) }
            return target
        }
    }

    // macOS: IFileOperation replaces a file and merges a folder into the existing one. The replaced item is set aside
    // under a hidden name first and only removed once the new one is in place, so a failed copy loses nothing.
    private static func replace(_ source: String, _ destination: String, move: Bool) throws {
        let manager = FileManager.default
        if isDirectory(source), isDirectory(destination) {
            for child in try manager.contentsOfDirectory(atPath: source) {
                let target = (destination as NSString).appendingPathComponent(child)
                let item = (source as NSString).appendingPathComponent(child)
                if exists(target) { try replace(item, target, move: move) }
                else if move { try manager.moveItem(atPath: item, toPath: target) }
                else { try manager.copyItem(atPath: item, toPath: target) }
            }
            if move { try manager.removeItem(atPath: source) }
            return
        }
        let aside = ((destination as NSString).deletingLastPathComponent as NSString)
            .appendingPathComponent(".\((destination as NSString).lastPathComponent).\(UUID().uuidString)")
        try manager.moveItem(atPath: destination, toPath: aside)
        do {
            if move { try manager.moveItem(atPath: source, toPath: destination) }
            else { try manager.copyItem(atPath: source, toPath: destination) }
        } catch {
            try? manager.removeItem(atPath: destination)
            try? manager.moveItem(atPath: aside, toPath: destination)
            throw error
        }
        try? manager.removeItem(atPath: aside)
    }

    // Upstream renames with NameCollisionOption.FailIfExists; moveItem already throws when the name is taken,
    // and still allows a case-only rename on a case-insensitive volume.
    @concurrent static func renameAsync(_ source: String, _ newName: String) async throws {
        try FileManager.default.moveItem(
            atPath: source, toPath: ((source as NSString).deletingLastPathComponent as NSString).appendingPathComponent(newName))
    }

    // macOS: FileOperationsHelpers.CreateOrUpdateLinkAsync writes .lnk and .url files -> a Finder alias (bookmark
    // file) or a symbolic link for a path, and a .webloc for a URL. Aliases carry no arguments.
    static func createOrUpdateLink(_ linkPath: String, _ targetPath: String, symbolic: Bool = false) -> Bool {
        do {
            if targetPath.hasPrefix("/") {
                if symbolic {
                    try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: targetPath)
                } else {
                    let bookmark = try URL(fileURLWithPath: targetPath).bookmarkData(options: .suitableForBookmarkFile)
                    try URL.writeBookmarkData(bookmark, to: URL(fileURLWithPath: linkPath))
                }
            } else {
                try PropertyListSerialization.data(fromPropertyList: ["URL": targetPath], format: .xml, options: 0)
                    .write(to: URL(fileURLWithPath: linkPath), options: .withoutOverwriting)
            }
            return true
        } catch {
            return false
        }
    }

    @concurrent static func deleteItemsAsync(_ source: [String]) async throws {
        for path in source { try FileManager.default.removeItem(atPath: path) }
    }

    enum ElevatedOperation: String { case copy, move, delete }

    // macOS: FileOperations run in an elevated helper process -> one admin shell run through the system password
    // prompt. The script text is fixed; every path reaches it as an AppleScript-quoted positional argument.
    // Each item is [path] for delete, or [source, target, "1" to replace an existing target] for copy and move.
    // ponytail: a replaced folder is swapped as a whole here, where the unprivileged path merges it.
    // A failed step keeps the staged items in a hidden .refiles.* folder beside the target rather than delete them.
    @concurrent static func runElevatedAsync(_ operation: ElevatedOperation, _ items: [[String]]) async throws {
        let script = """
            op="$1"; shift
            ex() { [ -e "$1" ] || [ -L "$1" ]; }
            while [ $# -gt 0 ]; do
              if [ "$op" = delete ]; then /bin/rm -rf -- "$1"; shift; continue; fi
              src="$1"; dest="$2"; replace="$3"; shift 3
              # Stage the new item next to the target, then rename it in; mv -n exits 0 even when it does nothing,
              # so each step is checked and the staging folder is only removed once the item is in place.
              [ "$replace" = 1 ] || ! ex "$dest" || exit 1
              stage="$(/usr/bin/mktemp -d -- "$(/usr/bin/dirname -- "$dest")/.refiles.XXXXXX")" || exit 1
              item="$stage/item"
              if [ "$op" = copy ]; then /bin/cp -RPp -- "$src" "$item"; else /bin/mv -n -- "$src" "$item"; fi
              ex "$item" || { /bin/rm -rf -- "$stage"; exit 1; }
              if ex "$dest"; then
                if [ "$replace" != 1 ]; then
                  if [ "$op" = copy ]; then /bin/rm -rf -- "$stage"; else /bin/mv -n -- "$item" "$src" && /bin/rmdir -- "$stage"; fi
                  exit 1
                fi
                /bin/mv -n -h -- "$dest" "$stage/old"
                ex "$stage/old" && ! ex "$dest" || exit 1
              fi
              /bin/mv -n -h -- "$item" "$dest"
              if ex "$item"; then
                ex "$stage/old" && /bin/mv -n -h -- "$stage/old" "$dest"
                exit 1
              fi
              /bin/rm -rf -- "$stage"
            done
            """
        let appleScript = """
            on run argv
              set cmd to "/bin/sh -c " & quoted form of (item 1 of argv) & " sh"
              repeat with i from 2 to count of argv
                set cmd to cmd & " " & quoted form of (item i of argv)
              end repeat
              do shell script cmd with administrator privileges
            end run
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", appleScript, script, operation.rawValue] + items.flatMap { $0 }
        let errors = Pipe()
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            // -128 is the user cancelling the password prompt.
            if message.contains("-128") { throw CancellationError() }
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                          userInfo: [NSLocalizedFailureReasonErrorKey: message.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
    }

    // A dangling symlink still occupies its name, so this must not follow links like fileExists(atPath:).
    static func exists(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    private static func isDirectory(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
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
