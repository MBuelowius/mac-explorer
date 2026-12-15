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

    // macOS: IFileOperation with its progress sink -> copyfile(3), which clones on APFS, keeps metadata and symlinks,
    // and reports copied bytes per file. A canceled or failed item's partial copy is removed.
    @concurrent static func copyItemsAsync(_ source: [String], _ destination: [String],
                                           progress: StatusCenterItemProgressModel? = nil) async throws -> [String] {
        if let progress { discover(source, progress) }
        var copied: [String] = []
        for (source, destination) in zip(source, destination) {
            try Task.checkCancellation()
            try checkNotSubfolder(source, destination)
            let target = getIncrementalName(destination)
            try copy(source, to: target, progress: progress)
            copied.append(target)
        }
        progress?.report()
        return copied
    }

    // A rename within a volume; across volumes the item is copied with progress and its source removed only after the
    // copy succeeded, so a canceled or failed move never loses the source.
    @concurrent static func moveItemsAsync(_ source: [String], _ destination: [String],
                                           progress: StatusCenterItemProgressModel? = nil) async throws -> [String] {
        let sizes = progress.map { discover(source, $0) } ?? []
        var moved: [String] = []
        for (index, (source, destination)) in zip(source, destination).enumerated() {
            try Task.checkCancellation()
            guard standardized(source) != standardized(destination) else {
                moved.append(source)
                continue
            }
            try checkNotSubfolder(source, destination)
            let target = getIncrementalName(destination)
            if isSameVolume(source, (target as NSString).deletingLastPathComponent) {
                try FileManager.default.moveItem(atPath: source, toPath: target)
                if let progress, sizes.indices.contains(index) {
                    progress.addProcessedItemsCount(sizes[index].count)
                    progress.setProcessedSize(progress.current.processedSize + sizes[index].size)
                    progress.report()
                }
            } else {
                try copy(source, to: target, progress: progress)
                try FileManager.default.removeItem(atPath: source)
            }
            moved.append(target)
        }
        progress?.report()
        return moved
    }

    // macOS: Windows .lnk shortcuts -> Finder alias files, which follow their target when it moves.
    @concurrent static func createLinksAsync(_ source: [String], _ destination: [String]) async throws {
        for (source, destination) in zip(source, destination) {
            let bookmark = try URL(fileURLWithPath: source).bookmarkData(options: .suitableForBookmarkFile)
            try URL.writeBookmarkData(bookmark, to: URL(fileURLWithPath: getIncrementalName(destination)))
        }
    }

    // Upstream renames with NameCollisionOption.FailIfExists; moveItem already throws when the name is taken,
    // and still allows a case-only rename on a case-insensitive volume.
    @concurrent static func renameAsync(_ source: String, _ newName: String) async throws {
        try FileManager.default.moveItem(
            atPath: source, toPath: ((source as NSString).deletingLastPathComponent as NSString).appendingPathComponent(newName))
    }

    @concurrent static func deleteItemsAsync(_ source: [String], progress: StatusCenterItemProgressModel? = nil) async throws {
        let sizes = progress.map { discover(source, $0) } ?? []
        for (index, path) in source.enumerated() {
            try Task.checkCancellation()
            try FileManager.default.removeItem(atPath: path)
            if let progress, sizes.indices.contains(index) {
                progress.fileName = (path as NSString).lastPathComponent
                progress.addProcessedItemsCount(sizes[index].count)
                progress.report()
            }
        }
    }

    // Upstream's discovery pass: counts every item and byte below the sources so the card can show totals and percentages.
    @discardableResult
    static func discover(_ source: [String], _ progress: StatusCenterItemProgressModel) -> [(count: Int64, size: Int64)] {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        let sizes = source.map { path -> (count: Int64, size: Int64) in
            func size(_ url: URL) -> Int64 {
                let values = try? url.resourceValues(forKeys: Set(keys))
                return values?.isRegularFile == true ? Int64(values?.fileSize ?? 0) : 0
            }
            let url = URL(fileURLWithPath: path)
            var result: (count: Int64, size: Int64) = (1, size(url))
            let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            guard !isLink, let children = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return result }
            for case let child as URL in children {
                result.count += 1
                result.size += size(child)
            }
            return result
        }
        progress.itemsCount = sizes.reduce(0) { $0 + $1.count }
        progress.totalSize = sizes.reduce(0) { $0 + $1.size }
        progress.enumerationCompleted = true
        progress.report()
        return sizes
    }

    private final class CopyContext {
        let progress: StatusCenterItemProgressModel?
        var processedSize: Int64

        init(_ progress: StatusCenterItemProgressModel?) {
            self.progress = progress
            processedSize = progress?.current.processedSize ?? 0
        }
    }

    private static let copyCallback: copyfile_callback_t = { what, stage, state, source, _, context in
        guard !Task.isCancelled, stage != COPYFILE_ERR, let context else { return COPYFILE_QUIT }
        let copy = Unmanaged<CopyContext>.fromOpaque(context).takeUnretainedValue()
        guard let progress = copy.progress else { return COPYFILE_CONTINUE }
        switch (what, stage) {
        case (COPYFILE_COPY_DATA, COPYFILE_PROGRESS):
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            progress.setProcessedSize(copy.processedSize + Int64(copied))
        case (COPYFILE_RECURSE_FILE, COPYFILE_FINISH):
            var info = stat()
            if let source, lstat(source, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG { copy.processedSize += Int64(info.st_size) }
            progress.setProcessedSize(copy.processedSize)
            progress.addProcessedItemsCount(1)
            progress.fileName = source.map { (String(cString: $0) as NSString).lastPathComponent }
        case (COPYFILE_RECURSE_DIR, COPYFILE_FINISH):
            progress.addProcessedItemsCount(1)
        default:
            return COPYFILE_CONTINUE
        }
        progress.report()
        return COPYFILE_CONTINUE
    }

    private static func copy(_ source: String, to target: String, progress: StatusCenterItemProgressModel?) throws {
        let context = CopyContext(progress)
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyCallback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(context).toOpaque())
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE | COPYFILE_NOFOLLOW_SRC)
        let result = withExtendedLifetime(context) { copyfile(source, target, state, flags) }
        guard result != 0 else { return }
        let code = errno
        try? FileManager.default.removeItem(atPath: target)
        try Task.checkCancellation()
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO, userInfo: [NSFilePathErrorKey: source])
    }

    private static func isSameVolume(_ source: String, _ directory: String) -> Bool {
        func volume(_ path: String) -> NSObject? {
            (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier) as? NSObject
        }
        guard let source = volume(source), let target = volume(directory) else { return true }
        return source.isEqual(target)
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
