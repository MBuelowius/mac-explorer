// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol NavigationHelpers: AnyObject {
    func openSelectedItemsAsync(_ paths: [String], withApplicationPicker: Bool) async throws
}

import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class MacOSNavigationHelpers: NavigationHelpers {
    // macOS: WinRT Launcher and Open With picker -> Launch Services and an application-only open panel.
    func openSelectedItemsAsync(_ paths: [String], withApplicationPicker: Bool) async throws {
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        guard withApplicationPicker else {
            for path in paths { try OpenItemAction.openFile(path) }
            return
        }
        let picker = NSOpenPanel()
        picker.title = "ChooseAnotherApp".getLocalizedResource()
        picker.prompt = "Open".getLocalizedResource()
        picker.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        picker.allowedContentTypes = [.applicationBundle]
        let keyWindow = NSApp.keyWindow
        let response = await withCheckedContinuation { continuation in
            if let keyWindow { picker.beginSheetModal(for: keyWindow) { continuation.resume(returning: $0) } }
            else { picker.begin { continuation.resume(returning: $0) } }
        }
        guard response == .OK, let application = picker.url else { return }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }
}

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

    // macOS: realpath keeps the /private prefix that resolvingSymlinksInPath and standardizedFileURL strip again, so a
    // symlinked folder such as /tmp resolves to a path that lists as a folder.
    var realPath: String {
        guard let pointer = realpath(path, nil) else { return path }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    var navigationParent: URL? {
        guard path != "/",
              (try? resourceValues(forKeys: [.isVolumeKey]).isVolume) != true else { return nil }
        return deletingLastPathComponent()
    }
}
