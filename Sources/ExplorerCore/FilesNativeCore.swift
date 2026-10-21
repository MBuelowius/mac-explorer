import Foundation

// Swift translation of ThirdParty/FilesCommunity/Core/Port.cs and Files Community's MIT-licensed
// FileExtensionHelpers.cs, upstream commit 37506839c60b405b5d6c4966052666842121bca9.
// https://github.com/files-community/Files (license: ThirdParty/FilesCommunity/Core/LICENSE)
public enum FilesNativeCore {
    public static var isAvailable: Bool { true }

    public static func verify() throws {
        try Task.checkCancellation()
    }

    public static func enumerate(_ folder: URL, showHidden: Bool) throws -> [URL] {
        try Task.checkCancellation()
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { showHidden || !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.path.utf16.lexicographicallyPrecedes($1.path.utf16) }
    }

    public static func checksum(_ file: URL, algorithm: String = "SHA256") throws -> String {
        try FileChecksum.digest(file, algorithm: algorithm)
    }

    public static func renamePlan(_ urls: [URL], find: String, replacement: String, prefix: String, suffix: String) throws -> [String] {
        try urls.map { url in
            try Task.checkCancellation()
            let name = url.lastPathComponent
            var directory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            let dot = name.lastIndex(of: ".")
            let ext = !directory.boolValue && dot != nil && dot != name.startIndex ? String(name[dot!...]) : ""
            var stem = String(name.dropLast(ext.count))
            if !find.isEmpty {
                stem = stem.replacingOccurrences(of: find, with: replacement, options: .literal)
            }
            let result = prefix + stem + suffix + ext
            guard !result.isEmpty, result != ".", result != "..", !result.contains("/"), !result.contains("\0") else {
                throw NSError(domain: "MacExplorer.Rename", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid planned name."])
            }
            return result
        }
    }

    private static let mediaExtensions: Set<String> = [
        "png", "bmp", "jpg", "jpeg", "jfif", "gif", "tiff", "tif", "webp", "jxr",
        "mp3", "m4a", "ogg", "oga", "wav", "wma", "aac", "adt", "adts", "cda", "flac",
        "avi", "mp4", "webm", "mov", "qt", "m4v", "mp4v", "3g2", "3gp2", "3gp", "3gpp", "mkv"
    ]

    public static func adaptiveLayout(_ urls: [URL]) throws -> String {
        var media = 0
        for url in urls {
            try Task.checkCancellation()
            var directory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            if !directory.boolValue && mediaExtensions.contains(url.pathExtension.lowercased()) { media += 1 }
        }
        return !urls.isEmpty && 100 * Float(media) / Float(urls.count) > 60 ? "icons" : "details"
    }
}
