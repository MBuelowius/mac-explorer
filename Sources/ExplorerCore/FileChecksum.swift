import Foundation
import CryptoKit

// Algorithms match Files Community's MIT-licensed ChecksumHelpers.cs;
// see ThirdParty/FilesCommunity/Core/Upstream/ChecksumHelpers.cs and ThirdParty/FilesCommunity/Core/LICENSE.
public enum FileChecksum {
    public static func sha256(_ url: URL) throws -> String {
        try digest(url, algorithm: "SHA256")
    }

    public static func digest(_ url: URL, algorithm: String) throws -> String {
        try Task.checkCancellation()
        let algorithm = algorithm.replacingOccurrences(of: "-", with: "").uppercased()
        guard ["CRC32", "MD5", "SHA1", "SHA256", "SHA384", "SHA512"].contains(algorithm) else {
            throw NSError(domain: "MacExplorer.Checksum", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported checksum algorithm."])
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else {
            throw NSError(domain: "MacExplorer.Checksum", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a regular file to calculate its checksum."])
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        var sha1 = Insecure.SHA1()
        var sha256 = SHA256()
        var sha384 = SHA384()
        var sha512 = SHA512()
        var crc: UInt32 = 0xffffffff
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else { break }
            switch algorithm {
            case "MD5": md5.update(data: chunk)
            case "SHA1": sha1.update(data: chunk)
            case "SHA256": sha256.update(data: chunk)
            case "SHA384": sha384.update(data: chunk)
            case "SHA512": sha512.update(data: chunk)
            default:
                for byte in chunk { crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xff)] }
            }
        }
        try Task.checkCancellation()
        let bytes: [UInt8]
        switch algorithm {
        case "MD5": bytes = Array(md5.finalize())
        case "SHA1": bytes = Array(sha1.finalize())
        case "SHA256": bytes = Array(sha256.finalize())
        case "SHA384": bytes = Array(sha384.finalize())
        case "SHA512": bytes = Array(sha512.finalize())
        default: return String(format: "%08x", crc ^ 0xffffffff)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static let crcTable: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1 }
        return crc
    }
}
