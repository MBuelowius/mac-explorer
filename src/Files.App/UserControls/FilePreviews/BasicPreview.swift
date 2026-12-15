// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class BasicPreview: NSView {
    let model: BasePreviewModel

    init(_ model: BasePreviewModel) {
        self.model = model
        super.init(frame: .zero)
        fill(with: Self.makeImageView(model.fileImage))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // macOS: WinUI's Viewbox with StretchDirection Both -> proportional scaling up and down.
    static func makeImageView(_ image: NSImage?) -> NSImageView {
        let imageView = NSImageView()
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return imageView
    }
}
