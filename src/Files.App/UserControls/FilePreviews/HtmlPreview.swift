// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Network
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
        // Content rules stop resource loads but not preconnects; a dead proxy refuses every connection the page could open.
        configuration.websiteDataStore.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 9))]
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        webView.navigationDelegate = self
        fill(with: webView)
        guard let url = try? viewModel.previewFile else { return }
        Task { [weak self] in
            // Selecting a file must not reach the network: remote images and stylesheets could report the read.
            let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}}]"#
            guard let self, let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "HtmlPreview", encodedContentRuleList: rules) else { return }
            webView.configuration.userContentController.add(list)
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
