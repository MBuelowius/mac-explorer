// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class NavigationToolbar: NSView {
    private let sidebarPaneToggleButton = ShellButton(
        resourceKey: "ToggleSidebar",
        symbolName: "sidebar.left",
        width: 36,
        height: 32
    )
    private let omnibar = NSTextField(labelWithString: "")
    var onToggleSidebar: (() -> Void)?

    init(currentPath: URL) {
        super.init(frame: .zero)

        sidebarPaneToggleButton.target = self
        sidebarPaneToggleButton.action = #selector(toggleSidebar(_:))
        sidebarPaneToggleButton.isEnabled = true
        sidebarPaneToggleButton.isHidden = true

        // macOS: WinUI button glyphs and breadcrumb Omnibar -> SF Symbols and a selectable, read-only path field.
        let back = ShellButton(resourceKey: "Back", symbolName: "arrow.left", width: 36, height: 32)
        let forward = ShellButton(resourceKey: "Forward", symbolName: "arrow.right", width: 36, height: 32)
        let up = ShellButton(resourceKey: "Up", symbolName: "arrow.up", width: 36, height: 32)
        let refresh = ShellButton(resourceKey: "Refresh", symbolName: "arrow.clockwise", width: 36, height: 32)

        let pageNavigationActions = NSStackView(views: [sidebarPaneToggleButton, back, forward, up, refresh])
        pageNavigationActions.spacing = 4
        pageNavigationActions.alignment = .centerY
        pageNavigationActions.detachesHiddenViews = true

        omnibar.font = .systemFont(ofSize: 13)
        omnibar.isSelectable = true
        omnibar.lineBreakMode = .byTruncatingMiddle
        omnibar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        omnibar.setAccessibilityLabel("AddressBar".getLocalizedResource())
        setCurrentPath(currentPath)

        let omnibarPathMode = ShellSurface(
            fillColor: App.brush("LayerFillColorDefaultBrush"),
            strokeColor: App.brush("CardStrokeColorDefaultBrush"),
            cornerRadius: 6
        )
        omnibarPathMode.addSubview(omnibar)
        omnibar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            omnibarPathMode.heightAnchor.constraint(equalToConstant: 32),
            omnibar.leadingAnchor.constraint(equalTo: omnibarPathMode.leadingAnchor, constant: 10),
            omnibar.trailingAnchor.constraint(equalTo: omnibarPathMode.trailingAnchor, constant: -10),
            omnibar.centerYAnchor.constraint(equalTo: omnibarPathMode.centerYAnchor)
        ])

        let rootGrid = ShellSurface(fillColor: App.brush("App.Theme.AddressBar.BackgroundBrush"))
        fill(with: rootGrid)
        rootGrid.addSubview(pageNavigationActions)
        rootGrid.addSubview(omnibarPathMode)
        pageNavigationActions.translatesAutoresizingMaskIntoConstraints = false
        omnibarPathMode.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            pageNavigationActions.leadingAnchor.constraint(equalTo: rootGrid.leadingAnchor, constant: 4),
            pageNavigationActions.centerYAnchor.constraint(equalTo: rootGrid.centerYAnchor),
            omnibarPathMode.leadingAnchor.constraint(equalTo: pageNavigationActions.trailingAnchor, constant: 4),
            omnibarPathMode.trailingAnchor.constraint(equalTo: rootGrid.trailingAnchor, constant: -4),
            omnibarPathMode.centerYAnchor.constraint(equalTo: rootGrid.centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func setCurrentPath(_ url: URL) {
        let path = url.path(percentEncoded: false)
        omnibar.stringValue = path
        omnibar.toolTip = path
    }

    func setSidebarToggleVisible(_ isVisible: Bool, isSidebarOpen: Bool) {
        sidebarPaneToggleButton.isHidden = !isVisible
        sidebarPaneToggleButton.state = isSidebarOpen ? .on : .off
    }

    @objc private func toggleSidebar(_ sender: NSButton) {
        onToggleSidebar?()
    }
}
