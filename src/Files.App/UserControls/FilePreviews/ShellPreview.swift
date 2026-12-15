// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import QuickLookUI

// macOS: a Win32 preview handler hosted in a child window -> QLPreviewView.
final class ShellPreview: NSView {
    let viewModel: ShellPreviewViewModel
    private let previewView = QLPreviewView(frame: .zero, style: .normal)!

    init(_ viewModel: ShellPreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        previewView.autostarts = false
        previewView.previewItem = (try? viewModel.previewFile).map { $0 as NSURL }
        fill(with: previewView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // Release the Quick Look generator before the view goes, as upstream releases the preview handler.
    func unloadPreview() {
        previewView.close()
    }
}
