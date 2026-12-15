// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import WebKit

// macOS: WebView2 serving the item's folder from a virtual host -> WKWebView reading the folder, scripts off.
final class HtmlPreview: NSView, WKNavigationDelegate {
    let viewModel: HtmlPreviewViewModel
    private let webView: WKWebView
    private var hasLoaded = false

    init(_ viewModel: HtmlPreviewViewModel) {
        self.viewModel = viewModel
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        webView.navigationDelegate = self
        fill(with: webView)
        if let url = try? viewModel.previewFile {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // The preview shows the file only; links clicked inside it do not navigate the pane away.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.targetFrame?.isMainFrame != false else { return .allow }
        defer { hasLoaded = true }
        return hasLoaded ? .cancel : .allow
    }
}
