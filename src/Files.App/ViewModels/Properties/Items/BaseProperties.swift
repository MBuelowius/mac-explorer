// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
class BaseProperties {
    let appInstance: any IShellPage
    let viewModel: SelectedItemsPropertiesViewModel

    init(viewModel: SelectedItemsPropertiesViewModel, appInstance: any IShellPage) {
        self.viewModel = viewModel
        self.appInstance = appInstance
    }

    func getBaseProperties() {}

    func getSpecialPropertiesAsync() async {}

    struct FolderSize: Sendable, Equatable {
        var size: Int64 = 0
        var sizeOnDisk: Int64 = 0
        var filesCount = 0
        var foldersCount = 0
    }

    // Adds the folder to the totals the view model shows, updating them while the walk goes on. Cancelling the
    // calling Task stops it.
    @discardableResult
    func calculateFolderSizeAsync(_ path: String) async -> FolderSize {
        let (stream, continuation) = AsyncStream.makeStream(of: FolderSize.self, bufferingPolicy: .bufferingNewest(1))
        let base = FolderSize(size: viewModel.itemSizeBytes, sizeOnDisk: viewModel.itemSizeOnDiskBytes,
                              filesCount: viewModel.filesCount, foldersCount: viewModel.foldersCount)
        async let total = Self.calculateFolderSize(URL(fileURLWithPath: path, isDirectory: true), progress: continuation)
        func show(_ partial: FolderSize) {
            viewModel.itemSizeBytes = base.size + partial.size
            viewModel.itemSize = SelectedItemsPropertiesViewModel.toSizeString(viewModel.itemSizeBytes)
            viewModel.itemSizeOnDiskBytes = base.sizeOnDisk + partial.sizeOnDisk
            viewModel.itemSizeOnDisk = SelectedItemsPropertiesViewModel.toSizeString(viewModel.itemSizeOnDiskBytes)
            viewModel.filesCount = base.filesCount + partial.filesCount
            viewModel.foldersCount = base.foldersCount + partial.foldersCount
            setItemsCountString()
        }
        for await partial in stream { show(partial) }
        let result = await total
        show(result)
        return result
    }

    // macOS: FindFirstFileEx recursion -> a FileManager enumeration. Symbolic links are counted neither as files nor
    // as folders, as upstream skips reparse points.
    @concurrent
    nonisolated static func calculateFolderSize(_ url: URL, progress: AsyncStream<FolderSize>.Continuation? = nil) async -> FolderSize {
        defer { progress?.finish() }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                              errorHandler: { _, _ in true }) else { return FolderSize() }
        var result = FolderSize()
        var lastReport = ContinuousClock.now
        while let child = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            guard let values = try? child.resourceValues(forKeys: Set(keys)), values.isSymbolicLink != true else { continue }
            if values.isDirectory == true {
                result.foldersCount += 1
            } else {
                result.filesCount += 1
                result.size += Int64(values.fileSize ?? 0)
                result.sizeOnDisk += Int64(values.totalFileAllocatedSize ?? 0)
            }
            if ContinuousClock.now - lastReport > .milliseconds(150) {
                progress?.yield(result)
                lastReport = .now
            }
        }
        return result
    }

    func setItemsCountString() {
        viewModel.filesAndFoldersCountString = viewModel.locationsCount > 0
            ? "PropertiesFilesAndFoldersAndLocationsCount".getLocalizedFormatResource(
                [viewModel.filesCount, viewModel.foldersCount, viewModel.locationsCount])
            : "PropertiesFilesAndFoldersCountString".getLocalizedFormatResource([viewModel.filesCount, viewModel.foldersCount])
    }

    struct Attributes {
        var isReadOnly = false
        var isHidden = false
        var isLocked = false
        var isCompressed = false
    }

    // macOS: Windows file attributes -> the owner write bit (read-only), the hidden and immutable flags, and UF_COMPRESSED.
    nonisolated static func getAttributes(_ path: String) -> Attributes {
        var info = stat()
        guard lstat(path, &info) == 0 else { return Attributes() }
        return Attributes(isReadOnly: info.st_mode & S_IWUSR == 0, isHidden: info.st_flags & UInt32(UF_HIDDEN) != 0,
                          isLocked: info.st_flags & UInt32(UF_IMMUTABLE) != 0,
                          isCompressed: info.st_flags & UInt32(UF_COMPRESSED) != 0)
    }

    // A locked item refuses every other change, so unlock first and lock last.
    nonisolated static func setAttributes(_ path: String, isReadOnly: Bool?, isHidden: Bool?, isLocked: Bool?) throws {
        var url = URL(fileURLWithPath: path)
        func set(_ apply: (inout URLResourceValues) -> Void) throws {
            var values = URLResourceValues()
            apply(&values)
            try url.setResourceValues(values)
        }
        if isLocked == false { try set { $0.isUserImmutable = false } }
        if let isHidden { try set { $0.isHidden = isHidden } }
        if let isReadOnly {
            let mode = try (FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0o644
            let newMode = isReadOnly ? mode & ~0o222 : mode | 0o200
            if newMode != mode { try FileManager.default.setAttributes([.posixPermissions: newMode], ofItemAtPath: path) }
        }
        if isLocked == true { try set { $0.isUserImmutable = true } }
    }

    // macOS: the Zone.Identifier stream that marks downloads -> the com.apple.quarantine extended attribute.
    nonisolated static func isQuarantined(_ path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    nonisolated static func removeQuarantine(_ path: String) {
        removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW)
    }

    nonisolated static func sizeOnDisk(_ path: String) -> Int64? {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize).map(Int64.init)
    }
}
