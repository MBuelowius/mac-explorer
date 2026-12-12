// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import QuickLookThumbnailing

@MainActor
enum FileThumbnailHelper {
    // macOS: Shell item icons and thumbnails -> NSWorkspace icons and Quick Look representations.
    static func getIconAsync(_ path: String) async throws -> NSImage {
        try Task.checkCancellation()
        return NSWorkspace.shared.icon(forFile: path)
    }

    static func getThumbnailAsync(_ url: URL, size: CGSize, scale: CGFloat) async throws -> NSImage {
        try Task.checkCancellation()
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
        let representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        try Task.checkCancellation()
        return representation.nsImage
    }
}
