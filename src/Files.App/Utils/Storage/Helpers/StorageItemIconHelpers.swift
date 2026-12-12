// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import UniformTypeIdentifiers

@MainActor
enum StorageItemIconHelpers {
    // macOS: placeholder files used to query Shell icons -> NSWorkspace icons keyed by UTType.
    static func getIconForItemType(_ fileExtension: String? = nil) -> NSImage {
        guard let fileExtension, !fileExtension.isEmpty else { return NSWorkspace.shared.icon(for: .folder) }
        let suffix = fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: suffix) ?? .data)
    }
}
