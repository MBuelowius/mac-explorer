// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: the Files.App.Views.Properties namespace, which keeps the properties GeneralPage apart from the settings one.
enum Properties {}

// macOS: a SidebarView with the navigation items and a Frame -> an NSSplitViewController with a source list sidebar,
// the page, and upstream's Save and Cancel bar.
@MainActor
final class MainPropertiesPage: NSSplitViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let mainPropertiesViewModel: MainPropertiesViewModel
    private let sidebar = NSTableView()
    private let pageHost = NSView()
    private let backwardNavigationButton = NSButton()

    init(parameter: PropertiesPageNavigationParameter) {
        mainPropertiesViewModel = MainPropertiesViewModel(parameter: parameter)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: makeSidebar())
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 240
        addSplitViewItem(sidebarItem)
        addSplitViewItem(NSSplitViewItem(viewController: makeContent()))

        mainPropertiesViewModel.pageChanged = { [weak self] in self?.showCurrentPage() }
        sidebar.reloadData()
        tryNavigateToPage(mainPropertiesViewModel.selectedNavigationItem.itemType)
    }

    // Navigates to specified properties page
    @discardableResult
    func tryNavigateToPage(_ pageType: PropertiesNavigationViewItemType) -> Bool {
        guard let index = mainPropertiesViewModel.navigationItems.firstIndex(where: { $0.itemType == pageType }) else { return false }
        sidebar.selectRowIndexes([index], byExtendingSelection: false)
        return true
    }

    func dispose() {
        mainPropertiesViewModel.dispose()
    }

    private func makeSidebar() -> NSViewController {
        let column = NSTableColumn(identifier: .init("Item"))
        sidebar.addTableColumn(column)
        sidebar.headerView = nil
        sidebar.style = .sourceList
        sidebar.rowSizeStyle = .default
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.setAccessibilityLabel("Properties".getLocalizedResource())
        let scroll = NSScrollView()
        scroll.documentView = sidebar
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let controller = NSViewController()
        controller.view = scroll
        return controller
    }

    private func makeContent() -> NSViewController {
        let save = NSButton(title: "Save".getLocalizedResource(), target: self, action: #selector(saveChangedProperties))
        save.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: self, action: #selector(cancelChangedProperties))
        cancel.keyEquivalent = "\u{1b}"
        for button in [save, cancel] { button.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true }

        backwardNavigationButton.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "Back".getLocalizedResource())
        backwardNavigationButton.bezelStyle = .accessoryBarAction
        backwardNavigationButton.isBordered = false
        backwardNavigationButton.target = self
        backwardNavigationButton.action = #selector(doBackwardNavigation)
        backwardNavigationButton.toolTip = "Back".getLocalizedResource()

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [backwardNavigationButton, spacer, cancel, save])
        bar.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        bar.spacing = 12

        let content = NSStackView(views: [pageHost, PropertiesStyles.separator(), bar])
        content.orientation = .vertical
        content.spacing = 0
        for view in content.arrangedSubviews { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        pageHost.setContentHuggingPriority(.init(1), for: .vertical)
        let controller = NSViewController()
        controller.view = content
        return controller
    }

    private func showCurrentPage() {
        pageHost.subviews.forEach { $0.removeFromSuperview() }
        if let page = mainPropertiesViewModel.currentPage { pageHost.fill(with: page) }
        backwardNavigationButton.isHidden = !mainPropertiesViewModel.canGoBack
    }

    @objc private func saveChangedProperties() {
        Task { await mainPropertiesViewModel.saveChangedPropertiesAsync() }
    }

    @objc private func cancelChangedProperties() {
        mainPropertiesViewModel.cancelChangedProperties()
    }

    @objc private func doBackwardNavigation() {
        mainPropertiesViewModel.doBackwardNavigation()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { mainPropertiesViewModel.navigationItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = mainPropertiesViewModel.navigationItems[row]
        let cell = NSTableCellView()
        let image = NSImageView(image: NSImage(systemSymbolName: item.symbolName, accessibilityDescription: nil) ?? NSImage())
        let text = NSTextField(labelWithString: item.text)
        cell.imageView = image
        cell.textField = text
        let row = NSStackView(views: [image, text])
        row.spacing = 6
        cell.fill(with: row, insets: NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = sidebar.selectedRow
        guard mainPropertiesViewModel.navigationItems.indices.contains(row) else { return }
        mainPropertiesViewModel.select(mainPropertiesViewModel.navigationItems[row])
    }
}
