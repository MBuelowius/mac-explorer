// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class ImagePreview: NSView {
    let viewModel: ImagePreviewViewModel

    init(_ viewModel: ImagePreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let imageView = BasicPreview.makeImageView(viewModel.imageSource)
        imageView.animates = true
        fill(with: imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
