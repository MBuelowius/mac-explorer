// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

@MainActor
final class WidgetContainerItem: NSView {
    enum Kind: String, CaseIterable {
        case quickAccess = "QuickAccess"
        case drives = "Drives"
        case networkLocations = "NetworkLocations"
        case fileTags = "FileTags"
        case recentFiles = "RecentFiles"

        @MainActor var visibility: ReferenceWritableKeyPath<any IGeneralSettingsService, Bool> {
            switch self {
            case .quickAccess: \.showQuickAccessWidget
            case .drives: \.showDrivesWidget
            case .networkLocations: \.showNetworkLocationsWidget
            case .fileTags: \.showFileTagsWidget
            case .recentFiles: \.showRecentFilesWidget
            }
        }

        @MainActor var expansion: ReferenceWritableKeyPath<any IGeneralSettingsService, Bool> {
            switch self {
            case .quickAccess: \.foldersWidgetExpanded
            case .drives: \.drivesWidgetExpanded
            case .networkLocations: \.networkLocationsWidgetExpanded
            case .fileTags: \.fileTagsWidgetExpanded
            case .recentFiles: \.recentFilesWidgetExpanded
            }
        }

        var settingKeys: (visibility: String, expansion: String) {
            ("Show\(rawValue)Widget", "\(self == .quickAccess ? "Folders" : rawValue)WidgetExpanded")
        }

        var title: String { rawValue.getLocalizedResource() }
    }

    let viewModel: any IWidgetViewModel
    let kind: Kind
    private let settings: any IGeneralSettingsService
    private let widget: NSView
    private let header: Button
    private let chevron = NSImageView()
    private var expandedBottom: NSLayoutConstraint!
    private var collapsedBottom: NSLayoutConstraint!

    init(kind: Kind, settings: any IGeneralSettingsService, widget: NSView, viewModel: any IWidgetViewModel,
         options: Button? = nil) {
        self.kind = kind
        self.settings = settings
        self.widget = widget
        self.viewModel = viewModel
        header = Button(label: kind.title)
        super.init(frame: .zero)

        // macOS: WinUI Expander -> a header button with an SF Symbols chevron and a settings-backed content view.
        // The title is a 13 pt semibold labelColor section header with the chevron after it, as in Finder's sidebar.
        let title = NSTextField(labelWithString: kind.title)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = .labelColor
        title.setAccessibilityElement(false)
        title.lineBreakMode = .byTruncatingTail
        header.addSubview(title)
        header.addSubview(chevron)
        header.translatesAutoresizingMaskIntoConstraints = false
        title.translatesAutoresizingMaskIntoConstraints = false
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        chevron.contentTintColor = .secondaryLabelColor
        chevron.setAccessibilityElement(false)
        header.invoke = { [weak self] in self?.toggleExpanded() }
        header.setAccessibilityRole(.disclosureTriangle)

        addSubview(header)
        addSubview(widget)
        widget.translatesAutoresizingMaskIntoConstraints = false
        // ExpanderMinHeight 48 holds the 32 pt ExpanderHeaderInnerHeight hover area centred.
        var constraints = [
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            header.heightAnchor.constraint(equalToConstant: 28),
            title.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            chevron.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            chevron.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            chevron.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            widget.leadingAnchor.constraint(equalTo: leadingAnchor),
            widget.trailingAnchor.constraint(equalTo: trailingAnchor),
            widget.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8)
        ]
        if let options {
            addSubview(options)
            options.translatesAutoresizingMaskIntoConstraints = false
            constraints += [
                options.trailingAnchor.constraint(equalTo: trailingAnchor),
                options.centerYAnchor.constraint(equalTo: header.centerYAnchor),
                options.widthAnchor.constraint(equalToConstant: 36),
                options.heightAnchor.constraint(equalToConstant: 32),
                header.trailingAnchor.constraint(lessThanOrEqualTo: options.leadingAnchor, constant: -4)
            ]
        } else {
            constraints.append(header.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor))
        }
        expandedBottom = widget.bottomAnchor.constraint(equalTo: bottomAnchor)
        collapsedBottom = header.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        NSLayoutConstraint.activate(constraints)
        updateExpansion()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func toggleExpanded() {
        settings[keyPath: kind.expansion].toggle()
    }

    func updateExpansion() {
        let expanded = settings[keyPath: kind.expansion]
        // macOS: disclosure convention, down when expanded and right when collapsed (issue #8).
        chevron.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        header.setAccessibilityValue(expanded as NSNumber)
        widget.isHidden = !expanded
        if expanded {
            collapsedBottom.isActive = false
            expandedBottom.isActive = true
        } else {
            expandedBottom.isActive = false
            collapsedBottom.isActive = true
        }
    }

    // macOS: WinUI card buttons and pointer states -> borderless items that show a system fill on hover and press,
    // as Finder's icon view does, instead of resting on a card.
    final class Button: NSButton {
        var invoke: (() -> Void)?
        var openInNewTab: (() -> Void)?
        var itemMenu: (() -> NSMenu?)?
        /// Shown only while the pointer is over the item, as Finder shows secondary item controls.
        var hoverOnlyView: NSView? { didSet { hoverOnlyView?.isHidden = !isHovered } }
        private var isHovered = false { didSet { hoverOnlyView?.isHidden = !isHovered; needsDisplay = true } }
        private var tracking: NSTrackingArea?

        init(label: String) {
            super.init(frame: .zero)
            title = ""
            isBordered = false
            target = self
            action = #selector(activate)
            setAccessibilityLabel(label)
            focusRingType = .exterior
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        // macOS: Fluent glyphs in secondary text colour -> SF Symbols in secondaryLabelColor.
        static func icon(_ symbol: String, label: String, size: CGFloat = 13) -> Button {
            let button = Button(label: label)
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
            icon.symbolConfiguration = .init(pointSize: size, weight: .regular)
            icon.contentTintColor = .secondaryLabelColor
            icon.setAccessibilityElement(false)
            button.fill(with: icon)
            button.toolTip = label
            return button
        }

        func showMenu(_ menu: NSMenu) {
            menu.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.minY), in: self)
        }

        @objc private func activate() { invoke?() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let hit = super.hitTest(point) else { return nil }
            return hit is NSButton && hit !== self ? hit : self
        }

        override func menu(for event: NSEvent) -> NSMenu? { itemMenu?() ?? super.menu(for: event) }

        override func otherMouseDown(with event: NSEvent) {
            if event.buttonNumber == 2, let openInNewTab { openInNewTab() }
            else { super.otherMouseDown(with: event) }
        }

        override func updateTrackingAreas() {
            if let tracking { removeTrackingArea(tracking) }
            let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                          owner: self, userInfo: nil)
            addTrackingArea(tracking)
            self.tracking = tracking
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) { isHovered = true }
        override func mouseExited(with event: NSEvent) { isHovered = false }
        override func highlight(_ flag: Bool) { super.highlight(flag); needsDisplay = true }

        override func draw(_ dirtyRect: NSRect) {
            if isHighlighted || isHovered {
                (isHighlighted ? NSColor.tertiarySystemFill : NSColor.quaternarySystemFill).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
            }
            super.draw(dirtyRect)
        }

        override var focusRingMaskBounds: NSRect { bounds }
        // macOS: the ring follows the hover shape instead of WinUI's focus visual inset inside it.
        override func drawFocusRingMask() {
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
    }

    // macOS: WinUI's tertiary card fill and 1 px card stroke -> a stroke-free system fill, as AppKit groups content.
    static func drawCard(in bounds: NSRect) {
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }

    static func imageView(_ image: NSImage?, size: CGFloat) -> NSImageView {
        let view = NSImageView()
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityElement(false)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: size),
            view.heightAnchor.constraint(equalToConstant: size)
        ])
        return view
    }

    // macOS: ItemsRepeater UniformGridLayout -> NSCollectionView with the same minimum sizes, column caps and gaps.
    final class Grid: NSCollectionView, NSCollectionViewDataSource {
        private let gridLayout: GridLayout
        private var buildView: (Int) -> NSView = { _ in NSView() }
        private let reuseID = NSUserInterfaceItemIdentifier("WidgetCard")

        init(width: CGFloat, height: CGFloat, fill: Bool, maximumColumns: Int = .max) {
            gridLayout = GridLayout(itemWidth: width, itemHeight: height, fillsWidth: fill, maximumColumns: maximumColumns)
            super.init(frame: .zero)
            collectionViewLayout = gridLayout
            backgroundColors = [.clear]
            isSelectable = false
            dataSource = self
            register(Card.self, forItemWithIdentifier: reuseID)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        func update(count: Int, buildView: @escaping (Int) -> NSView) {
            gridLayout.count = count
            self.buildView = buildView
            reloadData()
            gridLayout.invalidateLayout()
            invalidateIntrinsicContentSize()
        }

        override var intrinsicContentSize: NSSize {
            .init(width: NSView.noIntrinsicMetric, height: gridLayout.size(forWidth: bounds.width).height)
        }

        override func setFrameSize(_ newSize: NSSize) {
            let widthChanged = bounds.width != newSize.width
            super.setFrameSize(newSize)
            if widthChanged {
                gridLayout.invalidateLayout()
                invalidateIntrinsicContentSize()
            }
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { gridLayout.count }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = makeItem(withIdentifier: reuseID, for: indexPath)
            item.view.subviews.forEach { $0.removeFromSuperview() }
            item.view.fill(with: buildView(indexPath.item))
            return item
        }

        private final class Card: NSCollectionViewItem {
            override func loadView() { view = NSView() }
        }

        private final class GridLayout: NSCollectionViewLayout {
            let itemWidth: CGFloat
            let itemHeight: CGFloat
            let fillsWidth: Bool
            let maximumColumns: Int
            let spacing: CGFloat = 8
            var count = 0

            init(itemWidth: CGFloat, itemHeight: CGFloat, fillsWidth: Bool, maximumColumns: Int) {
                self.itemWidth = itemWidth
                self.itemHeight = itemHeight
                self.fillsWidth = fillsWidth
                self.maximumColumns = maximumColumns
                super.init()
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

            private func columns(forWidth width: CGFloat) -> Int {
                min(maximumColumns, max(1, Int((width + spacing) / (itemWidth + spacing))))
            }

            func size(forWidth width: CGFloat) -> NSSize {
                let columns = columns(forWidth: width)
                let rows = (count + columns - 1) / columns
                return NSSize(width: width, height: CGFloat(rows) * itemHeight + CGFloat(max(0, rows - 1)) * spacing)
            }

            override var collectionViewContentSize: NSSize { size(forWidth: collectionView?.bounds.width ?? 0) }

            override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
                let columns = columns(forWidth: collectionView?.bounds.width ?? 0)
                let rowHeight = itemHeight + spacing
                let first = min(count, max(0, Int(rect.minY / rowHeight)) * columns)
                let last = min(count, max(0, Int(rect.maxY / rowHeight) + 1) * columns)
                return (first..<last).compactMap {
                    let attributes = layoutAttributesForItem(at: IndexPath(item: $0, section: 0))
                    return attributes?.frame.intersects(rect) == true ? attributes : nil
                }
            }

            override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
                guard indexPath.item < count, let collectionView else { return nil }
                let width = collectionView.bounds.width
                let columns = columns(forWidth: width)
                let availableWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
                let cardWidth = max(0, fillsWidth ? availableWidth : min(itemWidth, availableWidth))
                let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
                attributes.frame = NSRect(x: CGFloat(indexPath.item % columns) * (cardWidth + spacing),
                                          y: CGFloat(indexPath.item / columns) * (itemHeight + spacing),
                                          width: cardWidth, height: itemHeight)
                return attributes
            }

            override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
                collectionView?.bounds.size != newBounds.size
            }
        }
    }
}
