// Copyright (c) Files Community
// Licensed under the MIT License.

import AVFoundation

final class MediaPreviewViewModel: BasePreviewModel {
    var togglePlaybackRequested: (() -> Void)?

    private(set) var source: AVPlayerItem?

    func togglePlayback() {
        togglePlaybackRequested?()
    }

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        source = AVPlayerItem(url: try previewFile)
        return []
    }

    func previewControlBaseUnloaded() {
        source = nil
    }
}
