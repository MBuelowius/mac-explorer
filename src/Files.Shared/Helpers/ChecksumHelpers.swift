// Copyright (c) Files Community
// Licensed under the MIT License.

import CryptoKit
import Foundation

public enum ChecksumHelpers {
    public static func calculateChecksumForPath(_ path: String) -> String {
        hex(Insecure.MD5.hash(data: Data(path.utf8))).uppercased()
    }

    public static func createCRC32(_ stream: FileHandle) async throws -> String {
        var crc = UInt32.max
        while let chunk = try readChunk(stream) {
            for byte in chunk {
                let index = Int((crc ^ UInt32(byte)) & 0xFF)
                crc = Self.crc32Table[index] ^ (crc >> 8)
            }
        }
        return String(format: "%08X", ~crc)
    }

    public static func createMD5(_ stream: FileHandle) async throws -> String {
        try digest(stream, using: Insecure.MD5())
    }

    public static func createSHA1(_ stream: FileHandle) async throws -> String {
        try digest(stream, using: Insecure.SHA1())
    }

    public static func createSHA256(_ stream: FileHandle) async throws -> String {
        try digest(stream, using: SHA256())
    }

    public static func createSHA384(_ stream: FileHandle) async throws -> String {
        try digest(stream, using: SHA384())
    }

    public static func createSHA512(_ stream: FileHandle) async throws -> String {
        try digest(stream, using: SHA512())
    }

    private static let crc32Table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in
            (value >> 1) ^ (value & 1 == 0 ? 0 : 0xEDB88320)
        }
    }

    private static func digest<Hash: HashFunction>(_ stream: FileHandle, using hash: Hash) throws -> String {
        var hash = hash
        while let chunk = try readChunk(stream) { hash.update(data: chunk) }
        return hex(hash.finalize())
    }

    private static func readChunk(_ stream: FileHandle) throws -> Data? {
        try Task.checkCancellation()
        guard let data = try stream.read(upToCount: 64 * 1024), !data.isEmpty else { return nil }
        return data
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
