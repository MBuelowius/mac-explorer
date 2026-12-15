// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import FilesShared
import Foundation

// macOS: SevenZipSharp and SharpZipLib -> the system's bsdtar (libarchive), which reads zip, 7z, rar, tar and its
// gzip, bzip2 and xz variants and writes zip, 7z and tar. A lone .gz, .bz2 or .xz stream goes through gzip, bzip2 or
// compression_tool. bsdtar refuses absolute and ".." entry paths without -P, which this never passes, and copies the
// archive's quarantine attribute to what it extracts. ZIPs with a password use libarchive directly.
// macOS: Status Center cards -> a published Foundation Progress per operation, which the Status Center and Finder
// can observe through Progress.addSubscriber(forFileURL:); cancelling it ends the tool.
@MainActor
final class StorageArchiveService: IStorageArchiveService {
    private let filesystemHelpers: any IFilesystemHelpers
    private let statusCenter: StatusCenterViewModel?
    private var inProgressArchives: Set<String> = []
    let compressionCompleted = PassthroughSubject<String, Never>()

    // macOS: upstream reports failures as Status Center cards; until the port has one, the card's header and
    // subheader are shown as a dialog.
    private let reportFailure: @MainActor (_ title: String, _ message: String) async -> Void

    init(filesystemHelpers: any IFilesystemHelpers,
         statusCenter: StatusCenterViewModel? = nil,
         reportFailure: @escaping @MainActor (String, String) async -> Void = { _ = await DialogDisplayHelper.showDialogAsync($0, $1) }) {
        self.filesystemHelpers = filesystemHelpers
        self.statusCenter = statusCenter
        self.reportFailure = reportFailure
    }

    private static func format(_ key: String, _ counts: [Int], _ arguments: String...) -> String {
        arguments.enumerated().reduce(key.getLocalizedFormatResource(counts)) { text, argument in
            text.replacingOccurrences(of: "{\(argument.offset + counts.count)}", with: argument.element)
        }
    }

    func isCompressionInProgress(_ archivePath: String) -> Bool { inProgressArchives.contains(archivePath) }

    func canCompress(_ items: [ListedItem]) -> Bool { !canDecompress(items) || items.count > 1 }

    func canDecompress(_ items: [ListedItem]) -> Bool {
        !items.isEmpty && (items.allSatisfy(\.isArchive) || items.allSatisfy { !$0.isFolder && FileExtensionHelpers.isZipFile($0.fileExtension) })
    }

    func compressAsync(_ compressionModel: any ICompressArchiveModel) async -> Bool {
        var archivePath = compressionModel.getArchivePath("")
        var index = 1
        while inProgressArchives.contains(archivePath) || FilesystemOperations.exists(archivePath) {
            index += 1
            archivePath = compressionModel.getArchivePath(" (\(index))")
        }
        compressionModel.archivePath = archivePath
        let progress = Self.publishedProgress(archivePath, nil, count: compressionModel.sources.count)
        compressionModel.progress = progress
        inProgressArchives.insert(archivePath)
        let isSuccess = await trackArchive(progress, sources: compressionModel.sources, destination: archivePath, compressing: true) {
            await compressionModel.runCreationAsync()
        }
        inProgressArchives.remove(archivePath)
        progress.unpublish()
        if isSuccess {
            compressionCompleted.send(archivePath)
        } else {
            if !compressionModel.isCancelled {
                let count = compressionModel.sources.count, archiveName = (archivePath as NSString).lastPathComponent
                await reportFailure(
                    Self.format("StatusCenter_CompressFailed_Header", [count], archiveName),
                    Self.format("StatusCenter_CompressFailed_SubHeader", [count], compressionModel.directory, archivePath))
            }
        }
        return isSuccess
    }

    func decompressAsync(_ archiveFilePath: String, _ destinationFolderPath: String, password: String = "",
                         encoding: String? = nil) async -> Bool {
        guard !archiveFilePath.isEmpty, !destinationFolderPath.isEmpty else { return false }
        let progress = Self.publishedProgress(destinationFolderPath, .decompressingAfterDownloading, count: 0)
        defer { progress.unpublish() }
        let isSuccess = await trackArchive(progress, sources: [archiveFilePath], destination: destinationFolderPath, compressing: false) {
            await extractAsync(archiveFilePath, destinationFolderPath, password, encoding, progress)
        }
        if !isSuccess, !progress.isCancelled {
            let archiveName = (archiveFilePath as NSString).lastPathComponent
            await reportFailure(
                Self.format("StatusCenter_DecompressFailed_Header", [], archiveName, (destinationFolderPath as NSString).lastPathComponent),
                Self.format("StatusCenter_DecompressFailed_SubHeader", [], archiveName,
                            (archiveFilePath as NSString).deletingLastPathComponent, destinationFolderPath))
        }
        return isSuccess
    }

    private func trackArchive(_ progress: Progress, sources: [String], destination: String, compressing: Bool,
                              operation: () async -> Bool) async -> Bool {
        guard let statusCenter else { return await operation() }
        func addCard(_ result: ReturnResult, count: Int64 = 0, cancel: (() -> Void)? = nil) -> StatusCenterItem {
            if compressing {
                return StatusCenterHelper.addCard_Compress(statusCenter, source: sources, destination: [destination],
                                                           result, itemsCount: count, cancel: cancel)
            }
            return StatusCenterHelper.addCard_Decompress(statusCenter, source: sources, destination: [destination],
                                                         result, itemsCount: count, cancel: cancel)
        }
        let card = addCard(.inProgress, cancel: { progress.cancel() })
        let report = card.progressEventSource
        let start = Date.now
        let observation = progress.observe(\.fractionCompleted, options: [.initial, .new]) { progress, _ in
            var snapshot = StatusCenterItemProgressModel.Snapshot(startTime: start)
            snapshot.itemsCount = progress.totalUnitCount
            snapshot.processedItemsCount = progress.completedUnitCount
            snapshot.enumerationCompleted = progress.totalUnitCount > 0
            report(snapshot)
        }
        let succeeded = await operation()
        observation.invalidate()
        statusCenter.removeItem(card)
        let result: ReturnResult = succeeded ? .success : progress.isCancelled || Task.isCancelled ? .cancelled : .failed
        _ = addCard(result, count: progress.totalUnitCount)
        return succeeded
    }

    private func extractAsync(_ archiveFilePath: String, _ destinationFolderPath: String, _ password: String,
                              _ encoding: String?, _ progress: Progress) async -> Bool {
        guard let entries = try? await getArchiveFileDataAsync(archiveFilePath) else { return false }
        progress.totalUnitCount = Int64(entries.filter { !$0.isDirectory }.count)
        do {
            try FileManager.default.createDirectory(atPath: destinationFolderPath, withIntermediateDirectories: true)
            if let rawStream = Self.rawStreamTool(archiveFilePath), Self.isRawStream(entries, archiveFilePath) {
                let target = FilesystemOperations.getIncrementalName(
                    (destinationFolderPath as NSString).appendingPathComponent(entries[0].fileName))
                FileManager.default.createFile(atPath: target, contents: nil)
                let output = FileHandle(forWritingAtPath: target)
                defer { try? output?.close() }
                let result = try await Self.runToolAsync(rawStream.tool, rawStream.arguments, standardOutput: output, progress: progress)
                guard result.status == 0, !progress.isCancelled else {
                    try? FileManager.default.removeItem(atPath: target)
                    return false
                }
                Self.copyQuarantine(from: archiveFilePath, to: target)
                return true
            }
            // macOS: SevenZipSharp wrote straight into the destination and overwrote what was there. Here the archive
            // is extracted into a staging folder on the same volume, which is dropped if extraction fails (a wrong
            // password leaves partial files), and its items are moved in through the copy/move conflict dialog.
            let stage = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: URL(fileURLWithPath: destinationFolderPath), create: true).path
            defer { try? FileManager.default.removeItem(atPath: stage) }
            if password.isEmpty {
                // A fresh placeholder prevents bsdtar from trying to prompt on a terminal.
                var arguments = ["-x", "-v", "-f", archiveFilePath, "-C", stage, "--passphrase", UUID().uuidString]
                if let encoding { arguments += ["--options", "hdrcharset=\(encoding)"] }
                let result = try await Self.runToolAsync("/usr/bin/bsdtar", arguments, progress: progress) { line in
                    if line.hasPrefix("x "), !line.hasSuffix("/") { progress.completedUnitCount += 1 }
                }
                guard result.status == 0 else { return false }
            } else {
                try await PasswordProtectedZip.extract(archiveFilePath, to: stage, password: password, encoding: encoding,
                                                       progress: progress)
            }
            guard !progress.isCancelled, !Task.isCancelled else { return false }
            let items = try FileManager.default.contentsOfDirectory(atPath: stage)
            let moveResult = try await filesystemHelpers.moveItemsAsync(
                items.map { (stage as NSString).appendingPathComponent($0) },
                items.map { (destinationFolderPath as NSString).appendingPathComponent($0) }, showDialog: false, recordHistory: false)
            if moveResult == .cancelled { progress.cancel() }
            return moveResult == .success
        } catch is CancellationError {
            progress.cancel()
            return false
        } catch {
            FileLoggerProvider().createLogger("Archives").warning("Could not extract an archive: \(error.localizedDescription)")
            return false
        }
    }

    func generateArchiveNameFromItems(_ items: [ListedItem]) -> String {
        guard let first = items.first?.itemPath else { return "" }
        return ((items.count == 1 ? first : (first as NSString).deletingLastPathComponent) as NSString).lastPathComponent
    }

    // macOS: 7-Zip's per-entry Encrypted flag -> bit 0 of the zip entry flags. libarchive cannot decrypt 7z or rar,
    // so only zip passwords are asked for (#23).
    func isEncryptedAsync(_ archiveFilePath: String) async -> Bool {
        await Task.detached { ArchiveEntryHelpers.zipCentralDirectory(archiveFilePath)?.contains { $0.flags & 1 != 0 } == true }.value
    }

    func isEncodingUndeterminedAsync(_ archiveFilePath: String) async -> Bool {
        guard (archiveFilePath as NSString).pathExtension.lowercased() == "zip" else { return false }
        return await !Self.legacyEntryNames(archiveFilePath).isEmpty
    }

    // ponytail: the first candidate that decodes every legacy name wins, where upstream's UtfUnknown scores
    // the byte statistics. Upgrade to a frequency detector if Asian zips pick the wrong code page.
    func detectEncodingAsync(_ archiveFilePath: String) async -> String? {
        let names = await Self.legacyEntryNames(archiveFilePath)
        return EncodingItem.defaults.compactMap(\.code).first { code in
            names.allSatisfy { String(data: $0, encoding: EncodingItem.stringEncoding(code)) != nil }
        }
    }

    func getArchiveFileDataAsync(_ archiveFilePath: String) async throws -> [ArchiveFileInfo] {
        // The C locale fixes the month names the listing prints.
        let result = try await Self.runToolAsync("/usr/bin/bsdtar", [
            "-t", "-v", "-f", archiveFilePath, "--passphrase", UUID().uuidString
        ], environment: ["LC_ALL": "C"])
        if result.status != 0 {
            // A lone compressed stream holds one nameless entry.
            guard Self.rawStreamTool(archiveFilePath) != nil else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError,
                              userInfo: [NSLocalizedFailureReasonErrorKey: result.errors])
            }
            return ArchiveEntryHelpers.getArchiveFileData([ArchiveFileInfo(fileName: "", isDirectory: false, size: 0)], archiveFilePath)
        }
        return ArchiveEntryHelpers.getArchiveFileData(ArchiveEntryHelpers.parseListing(String(decoding: result.output, as: UTF8.self)), archiveFilePath)
    }

    private static func isRawStream(_ entries: [ArchiveFileInfo], _ archiveFilePath: String) -> Bool {
        entries.count == 1 && entries[0].size == 0
            && entries[0].fileName == ArchiveEntryHelpers.getEntryName(ArchiveFileInfo(fileName: "", isDirectory: false, size: 0), archiveFilePath)
    }

    // Each tool writes the decompressed stream to standard output.
    private static func rawStreamTool(_ path: String) -> (tool: String, arguments: [String])? {
        switch (path as NSString).pathExtension.lowercased() {
        case "gz": ("/usr/bin/gzip", ["-dc", path])
        case "bz2": ("/usr/bin/bzip2", ["-dc", path])
        case "xz": ("/usr/bin/compression_tool", ["-decode", "-a", "lzma", "-i", path])
        default: nil
        }
    }

    nonisolated static func copyQuarantine(from source: String, to target: String) {
        let name = "com.apple.quarantine"
        let length = getxattr(source, name, nil, 0, 0, 0)
        guard length > 0 else { return }
        var value = [UInt8](repeating: 0, count: length)
        guard getxattr(source, name, &value, length, 0, 0) == length else { return }
        setxattr(target, name, value, length, 0, XATTR_NOFOLLOW)
    }

    // Names of zip entries stored without the UTF-8 flag that are not plain ASCII.
    @concurrent private static func legacyEntryNames(_ archiveFilePath: String) async -> [Data] {
        (ArchiveEntryHelpers.zipCentralDirectory(archiveFilePath) ?? [])
            .filter { $0.flags & 0x800 == 0 && $0.name.contains { $0 >= 0x80 } }
            .map(\.name)
    }

    static func publishedProgress(_ path: String, _ kind: Progress.FileOperationKind?, count: Int) -> Progress {
        let progress = Progress(totalUnitCount: Int64(count))
        progress.kind = .file
        progress.fileOperationKind = kind
        progress.fileURL = URL(fileURLWithPath: path)
        progress.isCancellable = true
        progress.publish()
        return progress
    }

    struct ToolResult: Sendable {
        let status: Int32
        let output: Data
        let errors: String
    }

    // Runs a system tool off the main actor with stdin on /dev/null, so it can never wait on a prompt. Each line the
    // tool writes to stderr goes to onErrorLine (bsdtar -v names one entry per line). Cancelling the task or the
    // progress terminates the tool.
    nonisolated static func runToolAsync(_ tool: String, _ arguments: [String], standardOutput: FileHandle? = nil,
                                         environment: [String: String]? = nil, progress: Progress? = nil,
                                         onErrorLine: (@Sendable (String) -> Void)? = nil) async throws -> ToolResult {
        nonisolated(unsafe) let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        let outputPipe = Pipe(), errorPipe = Pipe()
        process.standardOutput = standardOutput ?? outputPipe
        process.standardError = errorPipe
        // waitUntilExit can miss the exit on a GCD thread that has no run loop and block forever, so the
        // termination handler reports it instead.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try Task.checkCancellation()
        try process.run()
        progress?.cancellationHandler = { if process.isRunning { process.terminate() } }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    nonisolated(unsafe) var output = Data()
                    let group = DispatchGroup()
                    if standardOutput == nil {
                        DispatchQueue.global().async(group: group) { output = outputPipe.fileHandleForReading.readDataToEndOfFile() }
                    } else {
                        try? outputPipe.fileHandleForReading.close()
                    }
                    var errors = Data(), pending = Data()
                    while let chunk = try? errorPipe.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty {
                        errors.append(chunk)
                        pending.append(chunk)
                        while let newline = pending.firstIndex(of: 0x0A) {
                            onErrorLine?(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                            pending.removeSubrange(pending.startIndex...newline)
                        }
                    }
                    group.wait()
                    exited.wait()
                    continuation.resume(returning: ToolResult(
                        status: process.terminationStatus, output: output, errors: String(decoding: errors, as: UTF8.self)))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
