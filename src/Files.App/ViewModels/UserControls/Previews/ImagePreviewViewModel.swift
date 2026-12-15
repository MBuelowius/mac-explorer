// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class ImagePreviewViewModel: BasePreviewModel {
    private(set) var imageSource: NSImage?

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        let url = try previewFile
        let data = try await Task.detached { try Data(contentsOf: url, options: .mappedIfSafe) }.value
        // NSImage keeps every GIF frame, so the image view can animate it.
        imageSource = NSImage(data: data)
        return []
    }
}
