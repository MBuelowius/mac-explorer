import Foundation
import Testing
@testable import ExplorerCore

@Test func swiftEngineMaintainsNativeContracts() throws {
    try FilesNativeCore.verify()
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("日本語.txt", contents: "abc")
    _ = try fixture.file(".hidden")
    #expect(try FilesNativeCore.enumerate(fixture.root, showHidden: false).map(\.lastPathComponent) == ["日本語.txt"])
    #expect(try FilesNativeCore.enumerate(fixture.root, showHidden: true).count == 2)
    #expect(try FilesNativeCore.checksum(file, algorithm: "sha256") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(try FilesNativeCore.checksum(file, algorithm: "md5") == "900150983cd24fb0d6963f7d28e17f72")
    #expect(try FilesNativeCore.checksum(file, algorithm: "crc32") == "352441c2")
    #expect(try FilesNativeCore.renamePlan([file], find: "日本語", replacement: "Report", prefix: "Reviewed-", suffix: "") == ["Reviewed-Report.txt"])
    #expect(try FilesNativeCore.renamePlan([file], find: "日本語", replacement: "Report\\Notes", prefix: "", suffix: "") == ["Report\\Notes.txt"])
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(throws: (any Error).self) { try FilesNativeCore.renamePlan([file], find: "日本語", replacement: "../escape", prefix: "", suffix: "") }
    #expect(throws: (any Error).self) { try FilesNativeCore.enumerate(fixture.root.appendingPathComponent("missing"), showHidden: false) }
}

@Test func adaptiveLayoutUsesStrictMediaThresholdAndUpstreamExtensions() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let media = ["one.JXR", "two.ADTS", "three.3GPP", "four.jfif"].map { fixture.root.appendingPathComponent($0) }
    let text = fixture.root.appendingPathComponent("notes.txt")
    #expect(try FilesNativeCore.adaptiveLayout([]) == "details")
    #expect(try FilesNativeCore.adaptiveLayout(Array(media.prefix(3)) + [text, text]) == "details")
    #expect(try FilesNativeCore.adaptiveLayout(media + [text]) == "icons")
    let directory = fixture.root.appendingPathComponent("folder.jpg")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    #expect(try FilesNativeCore.adaptiveLayout([directory]) == "details")
    #expect(try FilesNativeCore.adaptiveLayout([fixture.root.appendingPathComponent("movie.wmv")]) == "details")
}

@Test func renamePreservesLastExtensionAndTreatsDirectoriesAsWholeNames() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let folder = fixture.root.appendingPathComponent("folder.txt")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let urls = ["report.tar.gz", ".hidden", "Report.txt", "report."].map { fixture.root.appendingPathComponent($0) } + [folder]
    #expect(try FilesNativeCore.renamePlan(urls, find: "report", replacement: "new", prefix: "P-", suffix: "-S") == ["P-new.tar-S.gz", "P-.hidden-S", "P-Report-S.txt", "P-new-S.", "P-folder.txt-S"])
    #expect(try FilesNativeCore.renamePlan([urls[0]], find: "", replacement: "ignored", prefix: "", suffix: "") == ["report.tar.gz"])
    for invalid in ["", ".", "..", "bad/name", "bad\0name"] {
        #expect(throws: (any Error).self) {
            try FilesNativeCore.renamePlan([fixture.root.appendingPathComponent("plain")], find: "plain", replacement: invalid, prefix: "", suffix: "")
        }
    }
}
