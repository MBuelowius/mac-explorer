// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol NavigationHelpers: AnyObject {
    func openSelectedItemsAsync(_ paths: [String], withApplicationPicker: Bool) async throws
}

import Foundation

// macOS: WinUI path normalization and drive roots -> file URLs and mounted volume roots.
extension URL {
    static func navigationURL(_ input: String, relativeTo directory: String?) -> URL? {
        let path = (input as NSString).expandingTildeInPath
        if let fileURL = URL(string: path), fileURL.isFileURL {
            return fileURL.standardizedFileURL
        }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        guard !path.isEmpty, let directory, directory.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: directory, isDirectory: true)
            .appendingPathComponent(path).standardizedFileURL
    }

    var navigationParent: URL? {
        guard path != "/",
              (try? resourceValues(forKeys: [.isVolumeKey]).isVolume) != true else { return nil }
        return deletingLastPathComponent()
    }
}
