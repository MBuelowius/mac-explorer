import Foundation
import Testing
@testable import ExplorerCore

@Test func checksumMatchesSHA256KnownVectors() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("checksum.txt")
    try Data("abc".utf8).write(to: file)
    #expect(try FileChecksum.sha256(file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    try Data().write(to: file)
    #expect(try FileChecksum.sha256(file) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
}

@Test func checksumRejectsDirectories() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    #expect(throws: (any Error).self) { try FileChecksum.sha256(fixture.root) }
}

@Test func savedTabsRestoreWithoutCompanionAndRoundTripDualPane() throws {
    let original = SavedTab(path: "/tmp", options: BrowseOptions(), icons: false, companionPath: "/Users", viewMode: "gallery", iconGrouping: "kind", windowFrame: "{{100, 80}, {1280, 760}}")
    let encoded = try JSONEncoder().encode(original)
    #expect(try JSONDecoder().decode(SavedTab.self, from: encoded).companionPath == "/Users")
    #expect(try JSONDecoder().decode(SavedTab.self, from: encoded).viewMode == "gallery")
    #expect(try JSONDecoder().decode(SavedTab.self, from: encoded).iconGrouping == "kind")
    #expect(try JSONDecoder().decode(SavedTab.self, from: encoded).windowFrame == original.windowFrame)
    var legacy = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    legacy.removeValue(forKey: "companionPath")
    legacy.removeValue(forKey: "viewMode")
    legacy.removeValue(forKey: "iconGrouping")
    legacy.removeValue(forKey: "windowFrame")
    let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(decoded.companionPath == nil)
    #expect(decoded.viewMode == nil)
    #expect(decoded.windowFrame == nil)
    #expect(decoded.path == "/tmp")
}

@Test func allSixChecksumsMatchKnownVectors() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("vectors", contents: "abc")
    let vectors: [(String, String, String)] = [
        ("CRC32", "352441c2", "00000000"),
        ("MD5", "900150983cd24fb0d6963f7d28e17f72", "d41d8cd98f00b204e9800998ecf8427e"),
        ("SHA-1", "a9993e364706816aba3e25717850c26c9cd0d89d", "da39a3ee5e6b4b0d3255bfef95601890afd80709"),
        ("sha-256", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        ("SHA384", "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7", "38b060a751ac96384cd9327eb1b1e36a21fdb71114be07434c0cc7bf63f6e1da274edebfe76f65fbd51ad2f14898b95b"),
        ("SHA512", "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f", "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e")
    ]
    for (algorithm, abc, _) in vectors {
        #expect(try FilesNativeCore.checksum(file, algorithm: algorithm) == abc)
        #expect(throws: (any Error).self) { try FilesNativeCore.checksum(fixture.root, algorithm: algorithm) }
    }
    try Data().write(to: file)
    for (algorithm, _, empty) in vectors { #expect(try FilesNativeCore.checksum(file, algorithm: algorithm) == empty) }
    #expect(throws: (any Error).self) { try FilesNativeCore.checksum(file, algorithm: "SHA3") }
}

@Test func checksumHonorsTaskCancellation() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("cancelled", contents: "abc")
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try FilesNativeCore.checksum(file)
    }
    do {
        _ = try await task.value
        Issue.record("Cancelled checksum returned a digest")
    } catch is CancellationError {
        #expect(task.isCancelled)
    }
}

@Test func checksumsStreamAcrossChunkBoundaries() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("multiple-chunks")
    try Data(repeating: 0x61, count: 2_097_153).write(to: file)
    // Fixed reference values from OpenSSL; CRC32 from the gzip trailer.
    let vectors = [
        "CRC32": "f0239c76",
        "MD5": "f0a5d0aa0b425bf89a75a696a7c80347",
        "SHA1": "1033e05a22abcf83bc135a7fd16adf6b4ed51e1e",
        "SHA256": "16a429a1e5162fcf59e3079724763e9afafcef1e2c7f862571e9267b3d959113",
        "SHA384": "958d969ec6d47140d1d6e9f32da9888d1f352542aff4d747a9f36637b00ef6b0ed6166551942babac62707ade35a090e",
        "SHA512": "d241db38ec226ae771abe8facbede9132c6e5626a2dc156a720396eff508ef12b66dacc9a2b94f25445a160efd26c486d788adc8b77847c8fe3c6bc4202f03f8"
    ]
    for (algorithm, expected) in vectors { #expect(try FilesNativeCore.checksum(file, algorithm: algorithm) == expected) }
}
