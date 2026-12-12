// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum PathHelpers {
    public static func combine(_ folder: String, _ name: String) -> String {
        if folder.isEmpty || name.hasPrefix("/") { return name }
        if name.isEmpty { return folder }
        return (folder as NSString).appendingPathComponent(name)
    }

    public static func tryGetFullPath(_ commandName: String) -> String? {
        // macOS: where.exe and executable extension checks -> PATH lookup and executable permissions.
        if commandName.isEmpty { return nil }
        if commandName.contains("/") {
            let path = URL(filePath: commandName).standardizedFileURL.path
            return isExecutable(path) ? path : nil
        }

        let searchPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for folder in searchPath.split(separator: ":", omittingEmptySubsequences: false) {
            let base = folder.isEmpty ? FileManager.default.currentDirectoryPath : String(folder)
            let path = URL(filePath: combine(base, commandName)).standardizedFileURL.path
            if isExecutable(path) { return path }
        }
        return nil
    }

    public static func isInSystemFontsFolder(_ path: String) -> Bool {
        // macOS: the Windows Fonts directory -> the system and local Library/Fonts directories.
        let path = URL(filePath: path).standardizedFileURL.path
        return path.hasPrefix("/System/Library/Fonts/") || path.hasPrefix("/Library/Fonts/")
    }

    private static func isExecutable(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }
}
