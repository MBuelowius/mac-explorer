// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class TabBar: NSView {
    private let horizontalTabView = NSGlassEffectView()
    private var tabLeading: NSLayoutConstraint!

    init(selectedTabItem: MainPageViewModel.TabItem) {
        let title = selectedTabItem.header
        let image = NSImage(systemSymbolName: "house", accessibilityDescription: nil) ?? NSImage()
        let homeTab = NSButton(title: title, image: image, target: nil, action: nil)
        super.init(frame: .zero)

        // macOS: WinUI TabView header material and caption-button padding -> Liquid Glass with room for AppKit's leading traffic lights.
        horizontalTabView.cornerRadius = 8

        let selectedTab = ShellSurface(
            fillColor: App.brush("TabViewItemHeaderBackgroundSelected"),
            cornerRadius: 6
        )
        homeTab.imagePosition = .imageLeading
        homeTab.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        homeTab.isBordered = false
        homeTab.alignment = .left
        homeTab.font = .systemFont(ofSize: 13, weight: .medium)
        homeTab.setAccessibilitySelected(true)
        homeTab.toolTip = title

        let closeTab = ShellButton(resourceKey: "CloseTab", symbolName: "xmark", width: 26, height: 26)
        closeTab.target = self
        closeTab.action = #selector(closeSelectedTab(_:))
        closeTab.isEnabled = true

        let tabContent = NSStackView(views: [homeTab, closeTab])
        tabContent.alignment = .centerY
        tabContent.spacing = 8
        selectedTab.fill(with: tabContent, insets: NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 4))
        selectedTab.widthAnchor.constraint(greaterThanOrEqualToConstant: 148).isActive = true
        selectedTab.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let tabBarAddNewTabButton = ShellButton(resourceKey: "NewTab", symbolName: "plus", width: 30, height: 30)
        let tabs = NSStackView(views: [selectedTab, tabBarAddNewTabButton])
        tabs.alignment = .centerY
        tabs.spacing = 4
        horizontalTabView.contentView = tabs

        let dragArea = DragArea()
        addSubview(dragArea)
        addSubview(horizontalTabView)
        dragArea.translatesAutoresizingMaskIntoConstraints = false
        horizontalTabView.translatesAutoresizingMaskIntoConstraints = false
        tabLeading = horizontalTabView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 80)

        NSLayoutConstraint.activate([
            dragArea.topAnchor.constraint(equalTo: topAnchor),
            dragArea.bottomAnchor.constraint(equalTo: bottomAnchor),
            dragArea.leadingAnchor.constraint(equalTo: horizontalTabView.trailingAnchor),
            dragArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabLeading,
            horizontalTabView.widthAnchor.constraint(equalToConstant: 182),
            horizontalTabView.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            horizontalTabView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func layout() {
        if let zoomButton = window?.standardWindowButton(.zoomButton), !zoomButton.isHidden {
            tabLeading.constant = max(80, convert(zoomButton.bounds, from: zoomButton).maxX + 8)
        } else {
            tabLeading.constant = 8
        }
        super.layout()
    }

    @objc private func closeSelectedTab(_ sender: Any?) {
        window?.performClose(sender)
    }

    private final class DragArea: NSView {
        override func mouseDown(with event: NSEvent) {
            // macOS: TabView's caption drag rectangle -> AppKit window dragging in the unused title-bar space.
            window?.performDrag(with: event)
        }
    }
}
