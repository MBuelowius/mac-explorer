// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

enum PreviewPanePositions {
    case none
    case right
    case bottom
}

@MainActor
final class InfoPane: NSView, NSMenuDelegate {
    private(set) var position = PreviewPanePositions.none

    private let commands = Ioc.default.getRequiredService(ICommandManager.self)
    private let contentPageContext = Ioc.default.getRequiredService(IContentPageContext.self)

    let viewModel = InfoPaneViewModel()

    // macOS: WinUI's radio buttons with an accent selection pill -> a native segmented control.
    private let tabs = NSSegmentedControl(
        labels: ["Details".getLocalizedResource(), "Preview".getLocalizedResource()], trackingMode: .selectOne, target: nil, action: nil
    )
    private let rootPreviewGrid = NSView()
    private let previewErrorText = NSTextField(wrappingLabelWithString: "NoItemSelected".getLocalizedResource())
    private let previewControlPresenter = NSView()
    private let previewLoadingIndicator = NSProgressIndicator()
    private let rootPropertiesScrollViewer = NSScrollView()
    private let details = NSStackView()
    private let detailsListHeader = NSTextField(wrappingLabelWithString: "")
    private let driveFormatAndTypeTextBlock = NSTextField(wrappingLabelWithString: "")
    private let usedSpaceTextBlock = NSTextField(wrappingLabelWithString: "")
    private let driveSpaceProgressBar = StorageBar()
    private let availableSpaceTextBlock = NSTextField(labelWithString: "")
    private let totalDriveSpaceTextBlock = NSTextField(labelWithString: "")
    private let driveSpaceGrid: NSGridView
    private let fileDetailsRepeater = NSStackView()
    private let detailsTagsList = NSStackView()
    private let tagItems = NSStackView()
    private let detailsOpenProperties = NSButton()
    private var changes: Set<AnyCancellable> = []
    private var dateDisplayTimer: Timer?
    private weak var observedItem: ListedItem?

    override var isFlipped: Bool { true }

    init() {
        driveSpaceGrid = NSGridView(views: [
            [availableSpaceTextBlock, totalDriveSpaceTextBlock],
            [NSTextField(labelWithString: "Available".getLocalizedResource()), NSTextField(labelWithString: "Total".getLocalizedResource())]
        ])
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("SelectedFilePreviewPane.AutomationProperties.Name".getLocalizedResource())
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1

        tabs.target = self
        tabs.action = #selector(tabSelected(_:))
        tabs.segmentStyle = .automatic

        previewErrorText.alignment = .center
        previewErrorText.textColor = .secondaryLabelColor
        previewLoadingIndicator.style = .spinning
        previewLoadingIndicator.controlSize = .regular
        rootPreviewGrid.setAccessibilityElement(true)
        rootPreviewGrid.setAccessibilityRole(.group)
        rootPreviewGrid.setAccessibilityLabel("PreviewPaneFilePreview.AutomationProperties.Name".getLocalizedResource())
        let cloudMenu = NSMenu()
        cloudMenu.delegate = self
        cloudMenu.addItem(withTitle: "PreviewPaneLoadCloudItemButton.Text".getLocalizedResource(), action: #selector(loadCloudItem(_:)), keyEquivalent: "")
            .target = self
        cloudMenu.items[0].toolTip = "PreviewPaneLoadCloudItemButton.ToolTipService.ToolTip".getLocalizedResource()
        rootPreviewGrid.menu = cloudMenu
        for view in [previewErrorText, previewControlPresenter, previewLoadingIndicator] {
            rootPreviewGrid.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            previewErrorText.centerXAnchor.constraint(equalTo: rootPreviewGrid.centerXAnchor),
            previewErrorText.centerYAnchor.constraint(equalTo: rootPreviewGrid.centerYAnchor),
            previewErrorText.widthAnchor.constraint(lessThanOrEqualTo: rootPreviewGrid.widthAnchor),
            previewLoadingIndicator.centerXAnchor.constraint(equalTo: rootPreviewGrid.centerXAnchor),
            previewLoadingIndicator.centerYAnchor.constraint(equalTo: rootPreviewGrid.centerYAnchor),
            previewControlPresenter.leadingAnchor.constraint(equalTo: rootPreviewGrid.leadingAnchor),
            previewControlPresenter.trailingAnchor.constraint(equalTo: rootPreviewGrid.trailingAnchor),
            previewControlPresenter.topAnchor.constraint(equalTo: rootPreviewGrid.topAnchor),
            previewControlPresenter.bottomAnchor.constraint(equalTo: rootPreviewGrid.bottomAnchor)
        ])

        // macOS: WinUI's 20 pt bold title -> the 15 pt semibold of an AppKit inspector heading.
        detailsListHeader.font = .systemFont(ofSize: 15, weight: .semibold)
        detailsListHeader.alignment = .center
        detailsListHeader.isSelectable = true
        driveFormatAndTypeTextBlock.alignment = .center
        driveFormatAndTypeTextBlock.isSelectable = true
        usedSpaceTextBlock.alignment = .center
        usedSpaceTextBlock.font = .systemFont(ofSize: 20, weight: .semibold)
        usedSpaceTextBlock.textColor = .controlAccentColor
        usedSpaceTextBlock.isSelectable = true
        driveSpaceProgressBar.trackBarHeight = 4
        driveSpaceProgressBar.valueBarHeight = 8
        driveSpaceGrid.column(at: 1).xPlacement = .trailing
        driveSpaceGrid.rowSpacing = 0
        availableSpaceTextBlock.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        totalDriveSpaceTextBlock.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        totalDriveSpaceTextBlock.textColor = .tertiaryLabelColor
        (driveSpaceGrid.cell(atColumnIndex: 1, rowIndex: 1).contentView as? NSTextField)?.textColor = .tertiaryLabelColor
        for field in [availableSpaceTextBlock, totalDriveSpaceTextBlock] { field.isSelectable = true }

        fileDetailsRepeater.orientation = .vertical
        fileDetailsRepeater.alignment = .leading
        fileDetailsRepeater.spacing = 0
        tagItems.orientation = .vertical
        tagItems.alignment = .leading
        tagItems.spacing = 2
        detailsTagsList.orientation = .vertical
        detailsTagsList.alignment = .leading
        detailsTagsList.spacing = 4
        detailsTagsList.addArrangedSubview(Self.headerTextBlock("FileTags".getLocalizedResource()))
        detailsTagsList.addArrangedSubview(tagItems)
        detailsOpenProperties.bezelStyle = .push
        detailsOpenProperties.title = "Properties".getLocalizedResource()
        detailsOpenProperties.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        detailsOpenProperties.imagePosition = .imageLeading
        detailsOpenProperties.toolTip = commands.openProperties.labelWithHotKey
        detailsOpenProperties.target = self
        detailsOpenProperties.action = #selector(openProperties(_:))

        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 8
        details.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 8, right: 12)
        for view in [detailsListHeader, driveFormatAndTypeTextBlock, usedSpaceTextBlock, driveSpaceProgressBar, driveSpaceGrid,
                     fileDetailsRepeater, detailsTagsList, detailsOpenProperties] {
            details.addArrangedSubview(view)
            if view !== detailsOpenProperties {
                view.widthAnchor.constraint(equalTo: details.widthAnchor, constant: -24).isActive = true
            }
        }
        details.setCustomSpacing(16, after: detailsListHeader)
        let documentView = FlippedView()
        documentView.fill(with: details)
        rootPropertiesScrollViewer.documentView = documentView
        rootPropertiesScrollViewer.drawsBackground = false
        rootPropertiesScrollViewer.hasVerticalScroller = true
        rootPropertiesScrollViewer.autohidesScrollers = true
        rootPropertiesScrollViewer.setAccessibilityLabel("PreviewPaneFileDetails.AutomationProperties.Name".getLocalizedResource())
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.widthAnchor.constraint(equalTo: rootPropertiesScrollViewer.contentView.widthAnchor).isActive = true

        for view in [tabs, rootPreviewGrid, rootPropertiesScrollViewer] { addSubview(view) }

        viewModel.propertyChanged.sink { [weak self] _ in self?.update() }.store(in: &changes)
        commands.propertyChanged.sink { [weak self] in self?.updateOpenProperties() }.store(in: &changes)
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func updateLayer() {
        layer?.backgroundColor = App.brush("App.Theme.InfoPane.BackgroundBrush").cgColor
        layer?.borderColor = App.brush("CardStrokeColorDefaultBrush").cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    func updatePosition(_ panelWidth: CGFloat) {
        position = panelWidth > 700 ? .right : .bottom
        needsLayout = true
    }

    // macOS: upstream's Grid with 2* and 3* rows (pane on the right) or columns (pane at the bottom); the Preview tab
    // collapses the properties track as upstream sets its row and column to 0.
    override func layout() {
        super.layout()
        let tabsSize = tabs.fittingSize
        tabs.frame = NSRect(x: ((bounds.width - tabsSize.width) / 2).rounded(), y: 12, width: tabsSize.width, height: tabsSize.height)
        let content = NSRect(x: 0, y: tabs.frame.maxY + 12, width: bounds.width, height: max(0, bounds.height - tabs.frame.maxY - 12))
        let showsProperties = viewModel.selectedTab == .details
        rootPropertiesScrollViewer.isHidden = !showsProperties
        guard showsProperties else {
            rootPreviewGrid.frame = content.insetBy(dx: 8, dy: 8)
            return
        }
        if position == .bottom {
            let previewWidth = (content.width * 2 / 5).rounded()
            rootPreviewGrid.frame = NSRect(x: content.minX, y: content.minY, width: previewWidth, height: content.height).insetBy(dx: 8, dy: 8)
            rootPropertiesScrollViewer.frame = NSRect(x: content.minX + previewWidth, y: content.minY, width: content.width - previewWidth, height: content.height)
        } else {
            let previewHeight = (content.height * 2 / 5).rounded()
            rootPreviewGrid.frame = NSRect(x: content.minX, y: content.minY, width: content.width, height: previewHeight).insetBy(dx: 8, dy: 8)
            rootPropertiesScrollViewer.frame = NSRect(x: content.minX, y: content.minY + previewHeight, width: content.width, height: content.height - previewHeight)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        dateDisplayTimer?.invalidate()
        dateDisplayTimer = nil
        guard window != nil else { return }
        // Relative dates ("2 minutes ago") move on while the pane is open; upstream ticks every second, a minute is enough.
        dateDisplayTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateFileDetails() }
        }
    }

    private func update() {
        let state = viewModel.previewPaneState
        tabs.selectedSegment = viewModel.selectedTab == .details ? 0 : 1
        if previewControlPresenter.subviews.first !== viewModel.previewPaneContent {
            previewControlPresenter.subviews.forEach { $0.removeFromSuperview() }
            if let content = viewModel.previewPaneContent { previewControlPresenter.fill(with: content) }
        }

        previewErrorText.stringValue = (state == .noItemSelected ? "NoItemSelected" : "DetailsPanePreviewNotAvaliableText").getLocalizedResource()
        previewErrorText.isHidden = ![.noItemSelected, .noPreviewAvailable, .noPreviewOrDetailsAvailable].contains(state)
        previewControlPresenter.isHidden = ![.previewAndDetailsAvailable, .driveStorageDetailsAvailable].contains(state)
        previewLoadingIndicator.isHidden = state != .loadingPreview
        if state == .loadingPreview { previewLoadingIndicator.startAnimation(nil) } else { previewLoadingIndicator.stopAnimation(nil) }

        let showsDetails = [.noPreviewAvailable, .previewAndDetailsAvailable].contains(state)
        let showsDrive = state == .driveStorageDetailsAvailable
        detailsListHeader.isHidden = ![.noPreviewAvailable, .previewAndDetailsAvailable, .loadingPreview, .driveStorageDetailsAvailable].contains(state)
        detailsListHeader.stringValue = viewModel.selectedItem?.name ?? ""
        fileDetailsRepeater.isHidden = !showsDetails
        detailsTagsList.isHidden = !showsDetails
        detailsOpenProperties.isHidden = !showsDetails && !showsDrive
        for view in [driveFormatAndTypeTextBlock, usedSpaceTextBlock, driveSpaceProgressBar, driveSpaceGrid] { view.isHidden = !showsDrive }
        if let drive = viewModel.selectedDriveItem {
            let format = NSMutableAttributedString(string: drive.filesystem + " ", attributes: [.foregroundColor: NSColor.labelColor])
            format.append(NSAttributedString(string: drive.typeText, attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
            driveFormatAndTypeTextBlock.attributedStringValue = format
            usedSpaceTextBlock.stringValue = drive.usedSpaceText
            driveSpaceProgressBar.value = drive.percentageUsed
            availableSpaceTextBlock.stringValue = drive.freeSpaceText
            totalDriveSpaceTextBlock.stringValue = drive.maxSpaceText
        }
        updateFileDetails()
        updateTagsItems()
        updateOpenProperties()
        observeSelectedItem()
        needsLayout = true
    }

    private func updateFileDetails() {
        fileDetailsRepeater.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for property in viewModel.selectedItem?.fileDetails ?? [] {
            let value = NSTextField(wrappingLabelWithString: property.valueText ?? "")
            value.isSelectable = true
            let row = NSStackView(views: [Self.headerTextBlock(property.name), value])
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 4
            row.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
            row.setAccessibilityLabel(property.name)
            fileDetailsRepeater.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: fileDetailsRepeater.widthAnchor).isActive = true
            value.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        }
    }

    // macOS: WinUI's tag pills in a wrap panel with an Edit Tags flyout -> borderless tag buttons and a pull-down menu
    // with the same tag toggles the item context menu shows.
    private func updateTagsItems() {
        tagItems.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for tag in viewModel.selectedItem?.fileTagsUI ?? [] {
            let button = NSButton(title: tag.name ?? "", target: self, action: #selector(tagItemTapped(_:)))
            button.isBordered = false
            button.image = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [tag.displayColor]))
            button.imagePosition = .imageLeading
            button.toolTip = tag.name
            button.identifier = tag.uid.map { NSUserInterfaceItemIdentifier($0) }
            tagItems.addArrangedSubview(button)
        }
        let editTags = NSPopUpButton(frame: .zero, pullsDown: true)
        editTags.isBordered = false
        editTags.menu?.delegate = self
        let title = NSMenuItem(title: "EditTags".getLocalizedResource(), action: nil, keyEquivalent: "")
        title.image = NSImage(systemSymbolName: "tag", accessibilityDescription: nil)
        editTags.menu?.addItem(title)
        editTags.setAccessibilityLabel("EditTags".getLocalizedResource())
        tagItems.addArrangedSubview(editTags)
    }

    private func updateOpenProperties() {
        detailsOpenProperties.isEnabled = commands.openProperties.isExecutable
    }

    // ListedItem is observable; tag edits and size updates arrive after the pane drew the item.
    private func observeSelectedItem() {
        guard let item = viewModel.selectedItem, item !== observedItem else { return }
        observedItem = item
        withObservationTracking {
            _ = item.fileTags
            _ = item.fileDetails
            _ = item.itemNameRaw
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observedItem = nil
                self?.update()
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu !== rootPreviewGrid.menu else {
            menu.items.first?.isEnabled = viewModel.showCloudItemButton
            return
        }
        while menu.items.count > 1 { menu.removeItem(at: 1) }
        let items = viewModel.selectedItem.map { [$0] } ?? []
        for item in FileTagsContextMenu.items(items, page: contentPageContext.shellPage as? BaseShellPage) { menu.addItem(item) }
    }

    @objc private func tabSelected(_ sender: NSSegmentedControl) {
        App.execute(sender.selectedSegment == 0 ? commands.toggleDetailsPane : commands.togglePreviewPane, in: window)
    }

    @objc private func loadCloudItem(_ sender: Any?) {
        viewModel.updateSelectedItemPreviewAsync(downloadItem: true)
    }

    @objc private func openProperties(_ sender: Any?) {
        App.execute(commands.openProperties, in: window)
    }

    // macOS: upstream submits a tag search; the port's tag locations list the items carrying the tag.
    @objc private func tagItemTapped(_ sender: NSButton) {
        guard let uid = sender.identifier?.rawValue else { return }
        contentPageContext.shellPage?.navigateToPath("tag:\(uid)")
    }

    private static func headerTextBlock(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        field.textColor = .tertiaryLabelColor
        return field
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
