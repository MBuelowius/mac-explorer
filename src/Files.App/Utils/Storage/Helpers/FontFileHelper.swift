// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
enum FontFileHelper {
    // macOS: WinRT and GDI font previews -> Quick Look font thumbnails.
    static func generateFontThumbnail(_ fontPath: String, size: Int) async throws -> NSImage {
        try await FileThumbnailHelper.getThumbnailAsync(
            URL(fileURLWithPath: fontPath), size: CGSize(width: size, height: size), scale: 1
        )
    }
}
