// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class FolderPreview: NSView {
    let model: FolderPreviewViewModel

    init(_ model: FolderPreviewViewModel) {
        self.model = model
        super.init(frame: .zero)
        fill(with: BasicPreview.makeImageView(model.thumbnail))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
