// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

@MainActor
final class AppearancePage: NSView {
    private let viewModel = AppearanceViewModel()
    private let bindings = SettingsBindings()
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        // macOS: the ColorPicker flyout -> NSColorWell's swatch popover and the system colour panel, with alpha.
        let colorButton = NSColorWell(style: .minimal)
        colorButton.supportsAlpha = true
        colorButton.setAccessibilityLabel("BackgroundColor".getLocalizedResource())
        b.onAction(colorButton) { [weak colorButton] in
            if let colorButton { vm.appThemeBackgroundColor = colorButton.color.argbHexString }
        }
        b.observe { [weak colorButton] in colorButton?.color = NSColor(argbHexString: vm.appThemeBackgroundColor) ?? .clear }
        let themeGrid = AppThemeResourcesGrid { vm.selectedAppThemeResources = $0 }
        b.observe { [weak themeGrid] in themeGrid?.update(vm.appThemeResources, selected: vm.selectedAppThemeResources) }

        let menu = NSMenu()
        menu.addItem(b.menuItem("Remove".getLocalizedResource()) { vm.removeBackgroundImage() })
        let selectImageButton = NSComboButton(title: "Browse".getLocalizedResource(), menu: menu, target: nil, action: nil)
        b.onAction(selectImageButton) { vm.selectBackgroundImage() }
        let opacity = NSSlider(value: 1, minValue: 0.1, maxValue: 1, target: nil, action: nil)
        opacity.numberOfTickMarks = 10
        opacity.allowsTickMarkValuesOnly = true
        opacity.setAccessibilityLabel("Opacity".getLocalizedResource())
        opacity.widthAnchor.constraint(equalToConstant: 140).isActive = true
        b.onAction(opacity) { [weak opacity] in
            if let opacity { vm.appThemeBackgroundImageOpacity = Float(opacity.doubleValue) }
        }
        b.observe { [weak opacity] in opacity?.doubleValue = Double(vm.appThemeBackgroundImageOpacity) }
        let backgroundImage = SettingsExpander(
            header: "BackgroundImage".getLocalizedResource(), icon: SettingsIcon.symbol("photo"), content: selectImageButton,
            items: [
                SettingsCard(header: "Opacity".getLocalizedResource(), content: opacity),
                popupCard("ImageFit", vm.imageStretchTypes.map(\.1), \.selectedImageStretchType),
                popupCard("VerticalAlignment", vm.imageVerticalAlignmentTypes.map(\.1), \.selectedImageVerticalAlignmentType),
                popupCard("HorizontalAlignment", vm.imageHorizontalAlignmentTypes.map(\.1), \.selectedImageHorizontalAlignmentType)
            ]
        )
        b.observe { [weak backgroundImage] in backgroundImage?.card.descriptionText = vm.appThemeBackgroundImageSource }

        // macOS: upstream shows this only in the Dev environment; the port has one environment and its address bar
        // honours ShowShelfPaneToggleButton, so the option is always offered.
        let shelfPaneSetting = toggleCard("ShowShelfPaneButtonInAddressBar", \.showShelfPaneToggleButton)
        let customizeToolbar = SettingsCard(header: "CustomizeToolbarDescription".getLocalizedResource())
        customizeToolbar.actionIconName = "arrow.up.forward.app"
        customizeToolbar.onClick = { vm.customizeToolbar() }

        let itemCountFormatChooser = b.popup(vm, items: vm.statusBarItemCountFormats.map(\.label), index: \.selectedStatusBarItemCountFormatIndex,
                                             label: "ItemCountFormat".getLocalizedResource())
        for (item, format) in zip(itemCountFormatChooser.itemArray, vm.statusBarItemCountFormats) { item.subtitle = format.sample }
        let itemCountFormat = SettingsCard(header: "ItemCountFormat".getLocalizedResource(), content: itemCountFormatChooser)
        b.observe { [weak itemCountFormat] in itemCountFormat?.isEnabled = vm.showStatusBar }

        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("Appearance".getLocalizedResource()),
            SettingsCard(header: "SettingsAppearanceTheme".getLocalizedResource(), icon: SettingsIcon.symbol("paintpalette"),
                         content: b.popup(vm, items: vm.themes, index: \.selectedThemeIndex, label: "SettingsAppearanceTheme".getLocalizedResource())),
            SettingsExpander(header: "BackgroundColor".getLocalizedResource(), icon: SettingsIcon.symbol("paintbrush"),
                             content: colorButton, itemsHeader: themeGrid),
            backgroundImage,
            SettingsCard(header: "Font".getLocalizedResource(), icon: SettingsIcon.symbol("textformat"),
                         content: b.popup(vm, items: vm.appThemeFontFamilyOptions.map(\.1), selection: \.selectedAppThemeFontFamilyOption,
                                          label: "Font".getLocalizedResource())),
            toggleCard("ShowTabActions", \.showTabActions, icon: SettingsIcon.path(PathIcons.tabActions)),
            SettingsExpander(header: "AddressBar".getLocalizedResource(), icon: SettingsIcon.path(PathIcons.webAsset), items: [
                shelfPaneSetting,
                popupCard("ShowStatusCenterButton", vm.statusCenterVisibilityOptions.map(\.1), \.selectedStatusCenterVisibilityOption)
            ]),
            SettingsExpander(header: "Toolbar".getLocalizedResource(), icon: SettingsIcon.path(PathIcons.toolbar),
                             content: b.toggle(vm, \.showToolbar, label: "ShowToolbar".getLocalizedResource()), items: [customizeToolbar]),
            SettingsExpander(header: "ShowStatusBar".getLocalizedResource(), icon: SettingsIcon.path(PathIcons.statusBar),
                             content: b.toggle(vm, \.showStatusBar, label: "ShowStatusBar".getLocalizedResource()), items: [itemCountFormat])
        ])
        fill(with: page)
        subscription = vm.propertyChanged.sink { [weak self] _ in self?.bindings.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func toggleCard(_ header: String, _ keyPath: ReferenceWritableKeyPath<AppearanceViewModel, Bool>, icon: NSView? = nil) -> SettingsCard {
        let header = header.getLocalizedResource()
        return SettingsCard(header: header, icon: icon, content: bindings.toggle(viewModel, keyPath, label: header))
    }

    private func popupCard(_ header: String, _ items: [String], _ keyPath: ReferenceWritableKeyPath<AppearanceViewModel, String>) -> SettingsCard {
        let header = header.getLocalizedResource()
        let popup = bindings.popup(viewModel, items: items, selection: keyPath, label: header)
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        return SettingsCard(header: header, content: popup)
    }
}

// macOS: the GridView of AppThemeResourcesItemTemplate previews -> a wrapping row of 120pt preview tiles.
@MainActor
private final class AppThemeResourcesGrid: NSView {
    private let onSelect: (AppThemeResourceItem) -> Void
    private var tiles: [Tile] = []
    private lazy var height = heightAnchor.constraint(equalToConstant: Tile.size.height)

    init(onSelect: @escaping (AppThemeResourceItem) -> Void) {
        self.onSelect = onSelect
        super.init(frame: .zero)
        height.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    func update(_ items: [AppThemeResourceItem], selected: AppThemeResourceItem) {
        if tiles.map(\.item) != items {
            tiles.forEach { $0.removeFromSuperview() }
            tiles = items.map { item in
                let tile = Tile(item: item)
                tile.target = self
                tile.action = #selector(select(_:))
                addSubview(tile)
                return tile
            }
            needsLayout = true
        }
        // Red and Rose Bright share a colour; like the GridView's SelectedItem, only the first match is selected.
        let index = items.firstIndex(of: selected)
        for (offset, tile) in tiles.enumerated() { tile.isSelected = offset == index }
    }

    @objc private func select(_ sender: Tile) { onSelect(sender.item) }

    override func layout() {
        super.layout()
        // GridViewItem margins: 4pt right and bottom.
        let columns = max(1, Int((bounds.width + 4) / (Tile.size.width + 4)))
        for (index, tile) in tiles.enumerated() {
            tile.frame = NSRect(x: CGFloat(index % columns) * (Tile.size.width + 4), y: CGFloat(index / columns) * (Tile.size.height + 4),
                                width: Tile.size.width, height: Tile.size.height)
        }
        let rows = (tiles.count + columns - 1) / columns
        let total = max(Tile.size.height, CGFloat(rows) * (Tile.size.height + 4) - 4)
        if height.constant != total { height.constant = total }
    }

    private final class Tile: NSButton {
        static let size = NSSize(width: 120, height: 92)
        let item: AppThemeResourceItem
        var isSelected = false {
            didSet {
                needsDisplay = true
                setAccessibilityValue(isSelected)
            }
        }

        init(item: AppThemeResourceItem) {
            self.item = item
            super.init(frame: .zero)
            isBordered = false
            title = ""
            toolTip = item.name
            setAccessibilityLabel(item.name)
            setAccessibilityRole(.radioButton)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            let border = App.brush("ControlElevationBorderBrush")
            let layer = App.brush("LayerOnMicaBaseAltFillColorDefaultBrush")
            let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            (NSColor(argbHexString: item.backgroundColor) ?? .clear).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 66).fill()
            // Tab bar: a 32pt tab between 1pt baseline segments, then the 50pt file area under it.
            border.setFill()
            NSRect(x: 0, y: 15, width: 4, height: 1).fill()
            NSRect(x: 36, y: 15, width: bounds.width - 36, height: 1).fill()
            let tab = NSBezierPath(roundedRect: NSRect(x: 4.5, y: 4.5, width: 31, height: 16), xRadius: 4, yRadius: 4)
            layer.setFill()
            tab.fill()
            border.setStroke()
            tab.stroke()
            layer.setFill()
            NSRect(x: 0, y: 16, width: bounds.width, height: 50).fill()
            border.setFill()
            NSRect(x: 0, y: 65.5, width: bounds.width, height: 0.5).fill()
            NSGraphicsContext.restoreGraphicsState()

            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            NSAttributedString(string: item.name, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor, .paragraphStyle: style
            ]).draw(in: NSRect(x: 4, y: 70, width: bounds.width - 8, height: 18))

            // GridViewItem selection: a 2pt accent border around the whole tile.
            if isSelected {
                NSColor.controlAccentColor.setStroke()
                let selection = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
                selection.lineWidth = 2
                selection.stroke()
            } else {
                border.setStroke()
                outline.stroke()
            }
        }

        override func drawFocusRingMask() {
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }
}
