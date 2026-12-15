// Copyright (c) Files Community
// Licensed under the MIT License.

import Darwin
import FilesShared
import Foundation

// macOS: SevenZipSharp's SevenZipCompressor -> bsdtar for plain archives and libarchive for AES-256 ZIP.
// The tools have no dictionary size, word size, thread count or 7z encryption options, so those settings
// are kept but not applied (#24), and 7z volumes are cut from the finished archive the way 7-Zip
// names them (.7z.001, .7z.002, ...); reading such volumes back is #25.
@MainActor
final class CompressArchiveModel: ICompressArchiveModel {
    private var archiveExtension: String {
        switch fileFormat {
        case .zip: ".zip"
        case .sevenZip: ".7z"
        case .tar: ".tar"
        case .gzip: ".gz"
        }
    }

    private var sevenZipVolumeSize: Int64 {
        let megaBytes: Int64 = switch splittingSize {
        case .none: 0
        case .mo10: 10
        case .mo100: 100
        case .mo1024: 1024
        case .mo2048: 2048
        case .mo5120: 5120
        case .fat4092: 4092
        case .cd650: 650
        case .cd700: 700
        case .dvd4480: 4480
        case .dvd8128: 8128
        case .bd23040: 23040
        }
        return megaBytes * 1000 * 1000
    }

    private var toolCompressionLevel: Int {
        switch compressionLevel {
        case .ultra: 9
        case .high: 7
        case .normal: 5
        case .low: 3
        case .fast: 1
        case .none: 0
        }
    }

    private var formatArguments: [String] {
        let level = toolCompressionLevel
        switch fileFormat {
        case .zip:
            return ["--format", "zip", "--options", level == 0 ? "zip:compression=store" : "zip:compression-level=\(level)"]
        case .sevenZip:
            return ["--format", "7zip", "--options",
                    level == 0 ? "7zip:compression=store" : "7zip:compression=lzma2,7zip:compression-level=\(level)"]
        case .tar:
            return ["--format", "pax"]
        case .gzip:
            return ["--format", "raw", "-z"]
        }
    }

    var progress: Progress?
    var archivePath = ""
    let directory: String
    let fileName: String
    let password: String
    let sources: [String]
    let fileFormat: ArchiveFormats
    let compressionLevel: ArchiveCompressionLevels
    let splittingSize: ArchiveSplittingSizes
    let dictionarySize: ArchiveDictionarySizes
    let wordSize: ArchiveWordSizes
    private(set) var isCancelled = false
    let cpuThreads: Int

    init(_ source: [String], _ directory: String, _ fileName: String, cpuThreads: Int, password: String? = nil,
         fileFormat: ArchiveFormats = .zip, compressionLevel: ArchiveCompressionLevels = .normal,
         splittingSize: ArchiveSplittingSizes = .none, dictionarySize: ArchiveDictionarySizes = .auto,
         wordSize: ArchiveWordSizes = .auto) {
        sources = source
        self.directory = directory
        self.fileName = fileName
        self.password = password ?? ""
        self.fileFormat = fileFormat
        self.compressionLevel = compressionLevel
        self.splittingSize = splittingSize
        self.dictionarySize = dictionarySize
        self.wordSize = wordSize
        self.cpuThreads = cpuThreads
    }

    func getArchivePath(_ suffix: String = "") -> String {
        (directory as NSString).appendingPathComponent("\(fileName)\(suffix)\(archiveExtension)")
    }

    func runCreationAsync() async -> Bool {
        let logger = FileLoggerProvider().createLogger("Archives")
        let sources = sources
        // Enumerate the sources ourselves, skipping items that cannot be archived (e.g. unreadable files), see #16240.
        let (root, entries, skippedItems) = await Self.enumerateAsync(sources)
        if !skippedItems.isEmpty {
            logger.warning("Skipped \(skippedItems.count) item(s) that could not be archived")
            // Ask the user whether to skip the items or cancel the operation, see #16240
            let dialogResult = await Ioc.default.getRequiredService(IDialogService.self)
                .showDialogAsync(CompressSkippedItemsDialogViewModel(skippedItems))
            guard dialogResult == .primary else {
                isCancelled = true
                return false
            }
        }

        progress?.totalUnitCount = Int64(entries.count)
        let listPath = (NSTemporaryDirectory() as NSString).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(atPath: listPath) }
        do {
            if fileFormat == .zip, !password.isEmpty {
                try await PasswordProtectedZip.create(from: root, entries: entries, at: archivePath, password: password,
                                                      compressionLevel: toolCompressionLevel, progress: progress)
                return true
            }
            let destination = URL(fileURLWithPath: archivePath)
            let manager = FileManager.default
            let stage = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: destination, create: true)
            defer { try? manager.removeItem(at: stage) }
            let stagedArchive = stage.appendingPathComponent(destination.lastPathComponent)

            // A NUL-separated list (-T --null) with -n archives exactly the enumerated entries, whatever their names.
            try Data(entries.joined(separator: "\0").utf8).write(to: URL(fileURLWithPath: listPath))
            let progress = progress
            let result = try await StorageArchiveService.runToolAsync(
                "/usr/bin/bsdtar",
                ["-c", "-v", "-n", "--null", "-f", stagedArchive.path] + formatArguments + ["-C", root, "-T", listPath],
                progress: progress
            ) { line in
                if line.hasPrefix("a ") { progress?.completedUnitCount += 1 }
            }
            isCancelled = progress?.isCancelled == true
            guard result.status == 0, !isCancelled else {
                if !isCancelled { logger.warning("Error compressing folder: \(result.errors)") }
                return false
            }
            if fileFormat == .sevenZip, sevenZipVolumeSize > 0 {
                try await Self.splitAsync(stagedArchive.path, sevenZipVolumeSize)
            }
            try Task.checkCancellation()
            guard progress?.isCancelled != true else { throw CancellationError() }
            let outputs = try manager.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
            let parent = destination.deletingLastPathComponent()
            let targets = outputs.map { parent.appendingPathComponent($0.lastPathComponent).path }
            guard !targets.contains(where: FilesystemOperations.exists) else { throw CocoaError(.fileWriteFileExists) }
            for (output, target) in zip(outputs, targets) {
                guard renamex_np(output.path, target, UInt32(RENAME_EXCL)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO, userInfo: [NSFilePathErrorKey: target])
                }
            }
            return true
        } catch is CancellationError {
            isCancelled = true
            return false
        } catch {
            logger.warning("Error compressing folder: \(error.localizedDescription)")
            return false
        }
    }

    // The entries are relative to the single selected folder, or to the folder holding the selection.
    @concurrent private static func enumerateAsync(_ sources: [String]) async -> (String, [String], [String]) {
        var items: [String] = [], skippedItems: [String] = []
        if sources.count == 1, isDirectory(sources[0]) {
            addArchivableItems(sources[0], "", &items, &skippedItems)
            return (sources[0], items, skippedItems)
        }
        for source in sources {
            addArchivableItems(source, (source as NSString).lastPathComponent, &items, &skippedItems)
        }
        return ((sources.first.map { ($0 as NSString).deletingLastPathComponent }) ?? "/", items, skippedItems)
    }

    private nonisolated static func isDirectory(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
    }

    private nonisolated static func addArchivableItems(_ path: String, _ entry: String, _ items: inout [String],
                                                       _ skippedItems: inout [String]) {
        guard isDirectory(path) else {
            let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
            if isLink || FileManager.default.isReadableFile(atPath: path) { items.append(entry) } else { skippedItems.append(path) }
            return
        }
        guard let children = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            // The directory contents are inaccessible (e.g. access denied)
            skippedItems.append(path)
            return
        }
        // Add the directory entry itself so empty directories are preserved
        if !entry.isEmpty { items.append(entry) }
        for child in children {
            addArchivableItems((path as NSString).appendingPathComponent(child),
                               entry.isEmpty ? child : "\(entry)/\(child)", &items, &skippedItems)
        }
    }

    @concurrent private static func splitAsync(_ archivePath: String, _ volumeSize: Int64) async throws {
        let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: archivePath))
        defer { try? input.close() }
        var volume = 0
        while true {
            let first = try input.read(upToCount: 1 << 20) ?? Data()
            if first.isEmpty, volume > 0 { break }
            volume += 1
            let volumePath = archivePath + String(format: ".%03d", volume)
            FileManager.default.createFile(atPath: volumePath, contents: nil)
            let output = try FileHandle(forWritingTo: URL(fileURLWithPath: volumePath))
            defer { try? output.close() }
            try output.write(contentsOf: first)
            var written = Int64(first.count)
            while written < volumeSize,
                  let chunk = try input.read(upToCount: Int(min(1 << 20, volumeSize - written))), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
                written += Int64(chunk.count)
            }
        }
        try FileManager.default.removeItem(atPath: archivePath)
    }
}
