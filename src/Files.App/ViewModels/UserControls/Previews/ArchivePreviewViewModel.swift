// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class ArchivePreviewViewModel: BasePreviewModel {
    struct ArchiveSummary: Equatable {
        var filesCount = 0
        var fileCount = 0
        var totalSize: Int64 = 0
        var folderCount: Int { filesCount - fileCount }
    }

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        var details: [FileProperty] = []
        if let listing = try? await Self.listArchiveAsync(try previewFile) {
            let zipFile = Self.parseListing(listing)
            let propertyItemCount = "DetailsArchiveItems".getLocalizedFormatResource([zipFile.filesCount, zipFile.fileCount, zipFile.folderCount])
            details.append(Self.getFileProperty("PropertyItemCount", propertyItemCount))
            details.append(Self.getFileProperty("PropertyUncompressedSize", ByteCountFormatter.string(fromByteCount: zipFile.totalSize, countStyle: .file)))
        }
        // Loads the thumbnail preview
        _ = try await super.loadPreviewAndDetailsAsync()
        return details
    }

    // macOS: SevenZipExtractor -> bsdtar's verbose listing; libarchive reads zip, 7z, rar, tar, gz and xz archives.
    @concurrent
    private nonisolated static func listArchiveAsync(_ url: URL) async throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = ["-tvf", url.path]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return String(decoding: data, as: UTF8.self)
    }

    // Each line reads like ls -l: mode, links, owner, group, size, date, name. Directory modes start with "d".
    nonisolated static func parseListing(_ listing: String) -> ArchiveSummary {
        var summary = ArchiveSummary()
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: true)
            guard fields.count > 4 else { continue }
            summary.filesCount += 1
            guard !fields[0].hasPrefix("d") else { continue }
            summary.fileCount += 1
            summary.totalSize += Int64(fields[4]) ?? 0
        }
        return summary
    }
}
