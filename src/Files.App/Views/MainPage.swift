// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

final class MainPage: NSView {
    private let viewModel: MainPageViewModel
    private let tabControl: TabBar
    private let navToolbar: NavigationToolbar
    private let sidebarControl: SidebarView
    private var isMinimalSidebar: Bool?

    init(viewModel: MainPageViewModel) {
        self.viewModel = viewModel
        tabControl = TabBar(selectedTabItem: viewModel.selectedTabItem)
        navToolbar = NavigationToolbar(currentPath: viewModel.selectedTabItem.path)

        let innerContent = Self.makeInnerContent()
        sidebarControl = SidebarView(
            innerContent: innerContent,
            openPaneLength: viewModel.sidebarWidth,
            paneBackgroundBrush: App.brush("App.Theme.Sidebar.BackgroundBrush"),
            accessibilityLabel: "Sidebar".getLocalizedResource()
        )
        super.init(frame: .zero)

        let root = ShellSurface(fillColor: App.brush("App.Theme.BackgroundBrush"))
        fill(with: root)
        for row in [tabControl, navToolbar, sidebarControl] {
            root.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: root.trailingAnchor)
            ])
        }

        NSLayoutConstraint.activate([
            tabControl.topAnchor.constraint(equalTo: root.topAnchor),
            tabControl.heightAnchor.constraint(equalToConstant: 44),
            navToolbar.topAnchor.constraint(equalTo: tabControl.bottomAnchor),
            sidebarControl.topAnchor.constraint(equalTo: navToolbar.bottomAnchor),
            sidebarControl.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        navToolbar.onToggleSidebar = { [weak self] in self?.toggleSidebar() }
        sidebarControl.onLightDismiss = { [weak self] in self?.toggleSidebar() }
        updateSidebarItems()

        let volumeEvents = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            volumeEvents.addObserver(self, selector: #selector(mountedVolumesChanged(_:)), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func layout() {
        let isMinimal = bounds.width < 641
        if isMinimalSidebar != isMinimal {
            isMinimalSidebar = isMinimal
            viewModel.isSidebarPaneOpen = !isMinimal
            applySidebarDisplayMode()
        }
        super.layout()
    }

    func navigateToNumberedTabKeyboardAccelerator(_ number: Int) {
        if viewModel.navigateToNumberedTabKeyboardAccelerator(number) {
            navToolbar.setCurrentPath(viewModel.selectedTabItem.path)
        }
    }

    private func toggleSidebar() {
        viewModel.isSidebarPaneOpen.toggle()
        applySidebarDisplayMode()
    }

    private func applySidebarDisplayMode() {
        let isMinimal = isMinimalSidebar == true
        let isPaneOpen = viewModel.isSidebarPaneOpen
        sidebarControl.setDisplayMode(isMinimal: isMinimal, isPaneOpen: isPaneOpen)
        navToolbar.setSidebarToggleVisible(isMinimal, isSidebarOpen: isPaneOpen)
    }

    @objc private nonisolated func mountedVolumesChanged(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.updateSidebarItems() }
    }

    private func updateSidebarItems() {
        sidebarControl.setMenuItems(
            home: viewModel.homeSidebarItem,
            pinnedTitle: "Pinned".getLocalizedResource(),
            pinned: viewModel.pinnedSidebarItems,
            drivesTitle: "Drives".getLocalizedResource(),
            drives: viewModel.driveSidebarItems
        )
    }

    private static func makeInnerContent() -> NSView {
        let rootGrid = NSView()
        let innerNavigationToolbar = Toolbar()
        let pageContent = NSView()
        // macOS: the translucent WinUI file-area brush -> the same brush composited over a solid surface for readable file content.
        let pane = ShellSurface(
            fillColor: App.brush("App.Theme.FileArea.BackgroundBrush"),
            underlay: App.brush("SolidBackgroundFillColorBaseBrush"),
            strokeColor: App.brush("CardStrokeColorDefaultBrush"),
            cornerRadius: 8
        )
        let statusBar = StatusBar()

        rootGrid.addSubview(innerNavigationToolbar)
        rootGrid.addSubview(pane)
        pane.addSubview(pageContent)
        pane.addSubview(statusBar)
        for view in [innerNavigationToolbar, pane, pageContent, statusBar] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }

        NSLayoutConstraint.activate([
            innerNavigationToolbar.topAnchor.constraint(equalTo: rootGrid.topAnchor),
            innerNavigationToolbar.leadingAnchor.constraint(equalTo: rootGrid.leadingAnchor),
            innerNavigationToolbar.trailingAnchor.constraint(equalTo: rootGrid.trailingAnchor),
            pane.topAnchor.constraint(equalTo: innerNavigationToolbar.bottomAnchor, constant: 4),
            pane.leadingAnchor.constraint(equalTo: rootGrid.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: rootGrid.trailingAnchor),
            pane.bottomAnchor.constraint(equalTo: rootGrid.bottomAnchor, constant: -8),
            pageContent.topAnchor.constraint(equalTo: pane.topAnchor),
            pageContent.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            pageContent.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            pageContent.widthAnchor.constraint(greaterThanOrEqualToConstant: 208),
            pageContent.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
            pageContent.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: pane.bottomAnchor)
        ])

        return rootGrid
    }
}
