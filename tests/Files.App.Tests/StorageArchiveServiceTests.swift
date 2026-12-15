// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct StorageArchiveServiceTests {
    let root: String
    let service: StorageArchiveService
    let statusCenter = StatusCenterViewModel()

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(component: "mx-archive-\(UUID().uuidString)").path
        // An Ioc without a dialog service keeps both items on a name conflict.
        service = StorageArchiveService(filesystemHelpers: FilesystemHelpers(
            trash: StorageTrashBinService(directory: URL(fileURLWithPath: root).appending(component: "settings")), ioc: Ioc()),
            statusCenter: statusCenter, reportFailure: { _, _ in })
        for folder in ["src/sub", "src/empty", "out"] {
            try FileManager.default.createDirectory(atPath: path(folder), withIntermediateDirectories: true)
        }
        try Data("a".utf8).write(to: URL(fileURLWithPath: path("src/a.txt")))
        try Data("b".utf8).write(to: URL(fileURLWithPath: path("src/sub/b.txt")))
    }

    func path(_ name: String) -> String { (root as NSString).appendingPathComponent(name) }

    func compress(_ format: ArchiveFormats, password: String? = nil) async -> CompressArchiveModel {
        let model = CompressArchiveModel([path("src")], root, "src", cpuThreads: 1, password: password, fileFormat: format)
        #expect(await service.compressAsync(model))
        return model
    }

    @Test(arguments: [ArchiveFormats.zip, .sevenZip])
    func compressedFolderExtractsToTheSameTree(_ format: ArchiveFormats) async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let model = await compress(format)
        let entries = try await service.getArchiveFileDataAsync(model.archivePath)
        #expect(Set(entries.map(\.fileName)) == ["a.txt", "sub", "sub/b.txt", "empty"])
        #expect(await service.decompressAsync(model.archivePath, path("out"), password: "", encoding: nil))
        #expect(try String(contentsOfFile: path("out/sub/b.txt"), encoding: .utf8) == "b")
        #expect(FileManager.default.fileExists(atPath: path("out/empty")))
        #expect(statusCenter.statusCenterItems.map(\.operation) == [.extract, .compressed])
        #expect(statusCenter.statusCenterItems.allSatisfy { $0.itemKind == .successful })
        #expect(statusCenter.fileActivityState == nil)
    }

    @Test func secondArchiveOfTheSameNameGetsASuffix() async {
        defer { try? FileManager.default.removeItem(atPath: root) }
        _ = await compress(.zip)
        #expect(await compress(.zip).archivePath == path("src (2).zip"))
    }

    @Test func encryptedZipNeedsItsPassword() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let password = "synthetic-Ä\nsecond line"
        let content = Data(repeating: 0x41, count: 160_000)
        try content.write(to: URL(fileURLWithPath: path("src/sub/日本語.txt")))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path("src/sub"))
        try FileManager.default.createSymbolicLink(atPath: path("src/link"), withDestinationPath: "a.txt")
        let archive = await compress(.zip, password: password).archivePath
        #expect(await service.isEncryptedAsync(archive))

        let quarantine = Array("0081;00000000;ArchiveTest;".utf8)
        try #require(setxattr(archive, "com.apple.quarantine", quarantine, quarantine.count, 0, 0) == 0)
        #expect(await !service.decompressAsync(archive, path("out"), password: "", encoding: nil))
        #expect(await !service.decompressAsync(archive, path("out"), password: "synthetic-Ä", encoding: nil))
        #expect(await service.decompressAsync(archive, path("out"), password: password, encoding: nil))
        let extracted = path("out/sub/日本語.txt")
        #expect(try Data(contentsOf: URL(fileURLWithPath: extracted)) == content)
        #expect(FileManager.default.fileExists(atPath: path("out/empty")))
        let permissions = try FileManager.default.attributesOfItem(atPath: path("out/sub"))[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o700)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: path("out/link")) == "a.txt")
        var attribute = [UInt8](repeating: 0, count: quarantine.count)
        #expect(getxattr(extracted, "com.apple.quarantine", &attribute, attribute.count, 0, 0) == quarantine.count)
        #expect(attribute == quarantine)
    }

    @Test func concurrentEncryptedArchivesOfTheSameNameGetDistinctPaths() async {
        defer { try? FileManager.default.removeItem(atPath: root) }
        async let first = compress(.zip, password: "synthetic-first").archivePath
        async let second = compress(.zip, password: "synthetic-second").archivePath
        let paths = await [first, second]
        #expect(Set(paths) == [path("src.zip"), path("src (2).zip")])
    }

    @Test(arguments: [nil, "synthetic"] as [String?])
    func zipCreationPreservesAnOccupiedDestinationAndHonorsCancellation(password: String?) async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let model = CompressArchiveModel([path("src")], root, "src", cpuThreads: 1, password: password)
        let archive = path("src.zip")
        let existing = Data("existing".utf8)
        model.archivePath = archive
        try existing.write(to: URL(fileURLWithPath: archive))
        #expect(await !model.runCreationAsync())
        #expect(try Data(contentsOf: URL(fileURLWithPath: archive)) == existing)

        let progress = Progress(totalUnitCount: 0)
        model.progress = progress
        model.archivePath = path("cancelled.zip")
        progress.cancel()
        #expect(await !model.runCreationAsync())
        #expect(model.isCancelled)
        #expect(!FileManager.default.fileExists(atPath: model.archivePath))
    }

    @Test func entryClimbingOutOfTheDestinationIsNotWritten() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let archive = path("evil.tar")
        let result = try await StorageArchiveService.runToolAsync(
            "/usr/bin/bsdtar", ["-c", "-f", archive, "-C", path("src"), "-s", ",^,../,", "a.txt"])
        #expect(result.status == 0)
        _ = await service.decompressAsync(archive, path("out"), password: "", encoding: nil)
        #expect(!FileManager.default.fileExists(atPath: path("a.txt")))
    }

    @Test func splitSevenZipIsCutIntoNumberedVolumes() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        // Random bytes do not compress, so the archive exceeds one 10 MB volume.
        try FileHandle(forReadingAtPath: "/dev/urandom")!.readData(ofLength: 11_000_000).write(to: URL(fileURLWithPath: path("src/big.bin")))
        let model = CompressArchiveModel([path("src")], root, "src", cpuThreads: 1, fileFormat: .sevenZip,
                                         compressionLevel: .none, splittingSize: .mo10)
        #expect(await service.compressAsync(model))
        let volumes = try FileManager.default.contentsOfDirectory(atPath: root).filter { $0.hasPrefix("src.7z.") }.sorted()
        #expect(volumes == ["src.7z.001", "src.7z.002"])
        #expect((try FileManager.default.attributesOfItem(atPath: path("src.7z.001"))[.size] as? NSNumber)?.intValue == 10_000_000)
    }

    @Test func listingParsesLinksEscapesAndOldDates() {
        let entries = ArchiveEntryHelpers.parseListing(#"""
            drwxr-xr-x  0 501    0           0 Dec 15 15:59 ./
            lrwxr-xr-x  0 0      0           0 Dec 15 16:00 ./my link -> a.txt
            -rw-r--r--  0 501    0          12 Jan  2  2020 ./Gr\303\274\303\237e back\\slash
            drwxr-xr-x  0 501    0           0 Dec 15 15:59 ./d/
            """#, now: Date(timeIntervalSince1970: 1_797_000_000))
        #expect(entries.map(\.fileName) == ["my link", "Grüße back\\slash", "d"])
        #expect(entries.map(\.isDirectory) == [false, false, true])
        #expect(entries[1].size == 12)
        #expect(entries[1].lastWriteTime.map { Calendar(identifier: .gregorian).component(.year, from: $0) } == 2020)
    }

    @Test func legacyShiftJISZipIsDetectedAndExtracted() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try Data("x".utf8).write(to: URL(fileURLWithPath: path("src/日本語.txt")))
        let archive = path("sj.zip")
        _ = try await StorageArchiveService.runToolAsync("/usr/bin/bsdtar", [
            "-c", "-f", archive, "--format", "zip", "--options", "zip:hdrcharset=SHIFT_JIS", "-C", path("src"), "日本語.txt"])
        #expect(await service.isEncodingUndeterminedAsync(archive))
        let encoding = await service.detectEncodingAsync(archive)
        #expect(encoding == "shift_jis")
        #expect(await service.decompressAsync(archive, path("out"), password: "", encoding: encoding))
        #expect(FileManager.default.fileExists(atPath: path("out/日本語.txt")))
    }

    @Test func loneGzipStreamExtractsToTheArchiveName() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let archive = path("note.txt.gz")
        FileManager.default.createFile(atPath: archive, contents: nil)
        let output = try FileHandle(forWritingTo: URL(fileURLWithPath: archive))
        _ = try await StorageArchiveService.runToolAsync("/usr/bin/gzip", ["-c", path("src/a.txt")], standardOutput: output)
        try output.close()
        #expect(await service.decompressAsync(archive, path("out"), password: "", encoding: nil))
        #expect(try String(contentsOfFile: path("out/note.txt"), encoding: .utf8) == "a")
    }

    @Test func extractionKeepsExistingFilesAndLeavesNothingOnFailure() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let archive = await compress(.zip, password: "secret").archivePath
        #expect(await !service.decompressAsync(archive, path("out"), password: "wrong", encoding: nil))
        #expect(try FileManager.default.contentsOfDirectory(atPath: path("out")).isEmpty)
        try Data("mine".utf8).write(to: URL(fileURLWithPath: path("out/a.txt")))
        #expect(await service.decompressAsync(archive, path("out"), password: "secret", encoding: nil))
        #expect(try String(contentsOfFile: path("out/a.txt"), encoding: .utf8) == "mine")
        #expect(try String(contentsOfFile: path("out/a (2).txt"), encoding: .utf8) == "a")
    }
}
