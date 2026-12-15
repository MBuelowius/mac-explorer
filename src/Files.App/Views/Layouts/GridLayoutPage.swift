// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class GridLayoutPage: BaseGroupableLayoutPage, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    // macOS: WinUI extended GridView selection and wrapping -> NSCollectionView with native keyboard navigation.
    private final class CollectionView: NSCollectionView {
        weak var page: GridLayoutPage?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted, let shell = page?.associatedInstance { shell.owner?.activate(shell) }
            if accepted { visibleItems().forEach { $0.view.needsDisplay = true } }
            return accepted
        }

        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned { visibleItems().forEach { $0.view.needsDisplay = true } }
            return resigned
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let page else { return nil }
            let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
            return page.contextMenu(for: path.flatMap { page.item(at: $0) }, event: event)
        }

        override func keyDown(with event: NSEvent) {
            if page?.handleKeyDown(event) == true { return }
            super.keyDown(with: event)
        }

        override func mouseDown(with event: NSEvent) {
            if let shell = page?.associatedInstance { shell.owner?.activate(shell) }
            let point = convert(event.locationInWindow, from: nil)
            if let page, indexPathForItem(at: point) == nil {
                page.trackSelection(from: event, in: self) { rectangle in
                    let attributes = collectionViewLayout?.layoutAttributesForElements(in: rectangle) ?? []
                    return Set(attributes.compactMap {
                        guard $0.representedElementCategory == .item, let index = $0.indexPath else { return nil }
                        return page.item(at: index)?.itemPath
                    })
                }
                return
            }
            super.mouseDown(with: event)
            let end = convert(window?.mouseLocationOutsideOfEventStream ?? event.locationInWindow, from: nil)
            guard hypot(point.x - end.x, point.y - end.y) < 6 else { return }
            if let path = indexPathForItem(at: point), let item = page?.item(at: path) {
                page?.openOnClick(item, event: event)
            } else if event.clickCount == 2, page?.commandsViewModel.folders.doubleClickToGoUp == true {
                page?.associatedInstance?.upClick()
            }
        }
    }

    private final class Tile: NSCollectionViewItem {
        let surface = TileSurface()

        override func loadView() { view = surface }

        override var isSelected: Bool {
            didSet { surface.selected = isSelected }
        }

        override var highlightState: NSCollectionViewItem.HighlightState {
            didSet { surface.highlighted = highlightState == .forSelection }
        }
    }

    // macOS: WinUI LocalRegularItemContainerStyle -> Finder's icon view selection: a grey rounded highlight behind
    // the icon and an accent pill behind the name instead of the accent border around the tile. The pill turns grey
    // when the collection does not have keyboard focus, like native selection, and carries focus in place of a ring
    // around the collection.
    private final class TileSurface: NSView {
        var card = false { didSet { needsDisplay = true } }
        weak var iconBox: NSBox? { didSet { needsDisplay = true } }
        weak var title: NSTextField? { didSet { needsDisplay = true } }
        var selected = false { didSet { needsDisplay = true } }
        var highlighted = false { didSet { needsDisplay = true } }
        weak var page: GridLayoutPage?
        var item: ListedItem?
        let checkbox = ItemSelectionCheckbox()
        private var hovered = false
        private var keyObservers: [any NSObjectProtocol] = []

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            addSubview(checkbox)
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6).isActive = true
            checkbox.topAnchor.constraint(equalTo: topAnchor, constant: 6).isActive = true
            checkbox.changed = { [weak self] selected in
                guard let self, let item else { return }
                page?.setCheckboxSelection(item, selected: selected)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override var wantsUpdateLayer: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            keyObservers.forEach(NotificationCenter.default.removeObserver)
            guard let window else { keyObservers = []; return }
            keyObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.needsDisplay = true }
                }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            hovered = true
            if let item { page?.itemEntered(item, modifiers: event.modifierFlags.intersection([.command, .shift, .control, .option])) }
            needsDisplay = true
        }
        override func mouseExited(with event: NSEvent) { hovered = false; page?.itemExited(); needsDisplay = true }

        override func updateLayer() {
            guard let layer else { return }
            let selected = selected || highlighted
            let focused = window?.isKeyWindow == true && (window?.firstResponder as? NSCollectionView).map(isDescendant(of:)) == true
            checkbox.update(selected: self.selected, visible: hovered || (self.selected && page?.showsSelectionCheckboxes == true), name: item?.name)
            iconBox?.fillColor = selected ? .unemphasizedSelectedContentBackgroundColor : hovered ? .quaternarySystemFill : .clear
            let pill: NSColor = selected ? focused ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor : .clear
            title?.layer?.backgroundColor = pill.cgColor
            title?.textColor = selected && focused ? .alternateSelectedControlTextColor : .labelColor
            layer.cornerRadius = 8
            layer.masksToBounds = true
            // macOS: the WinUI card brushes -> system fill and separator colours.
            layer.backgroundColor = (card ? NSColor.quinarySystemFill : .clear).cgColor
            layer.borderWidth = card ? 1 : 0
            layer.borderColor = NSColor.separatorColor.cgColor
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

    private static let sectionInset: CGFloat = 8
    private static let tile = NSUserInterfaceItemIdentifier("GridLayoutItem")
    private static let group = NSUserInterfaceItemIdentifier("GridLayoutGroup")
    private let collection = CollectionView()
    private let zoom: LayoutZoom
    private var mode: LayoutTypes { zoom.layout }
    private var settingsChanges: AnyCancellable?
    private var zoomSize = 1

    override var rowHeight: CGFloat {
        mode == .list ? LayoutSizeKindHelper.rowHeight(zoomSize) : super.rowHeight
    }
    override var itemIconSize: CGFloat { LayoutSizeKindHelper.getIconSize(zoom, size: zoomSize) }

    override init(_ arguments: BaseShellPage.NavigationArguments) {
        zoom = LayoutZoom(layout: arguments.associatedTabInstance.displayedLayoutType)!
        super.init(arguments)
        zoomSize = folderViewSettings.size(zoom)
        if mode == .list {
            // macOS: WinUI List tile template -> an NSTableView with a file name column.
            let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Name"))
            name.width = 260
            name.resizingMask = .autoresizingMask
            table.addTableColumn(name)
            table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            installTable()
        } else {
            let layout = AdaptiveGridView()
            layout.minimumLineSpacing = 4
            layout.minimumInteritemSpacing = 4
            layout.sectionInset = NSEdgeInsets(top: Self.sectionInset, left: Self.sectionInset, bottom: Self.sectionInset, right: Self.sectionInset)
            collection.frame = scrollView.contentView.bounds
            collection.autoresizingMask = .width
            collection.collectionViewLayout = layout
            collection.backgroundColors = [.clear]
            collection.isSelectable = true
            collection.allowsMultipleSelection = true
            collection.allowsEmptySelection = true
            // macOS: as in Finder's icon view, no ring around the whole collection inside the rounded pane; the tiles'
            // selection emphasis shows keyboard focus.
            collection.focusRingType = .none
            collection.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
            collection.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
            collection.registerForDraggedTypes([.fileURL])
            collection.register(Tile.self, forItemWithIdentifier: Self.tile)
            collection.register(NSView.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: Self.group)
            collection.page = self
            collection.dataSource = self
            collection.delegate = self
            scrollView.documentView = collection
        }
        settingsChanges = folderViewSettings.changes(matching: { [zoom] in $0 == zoom.rawValue }, read: { [zoom] in $0.size(zoom) })
            .sink { [weak self] size in
                self?.zoomSize = size
                self?.reloadItems()
            }
        reloadItems()
    }

    override func reloadItems() {
        super.reloadItems()
        guard mode != .list else { return }
        isUpdatingSelection = true
        collection.collectionViewLayout?.invalidateLayout()
        collection.reloadData()
        isUpdatingSelection = false
        updateSelection()
    }

    override func updateSelection() {
        if mode == .list { super.updateSelection(); return }
        guard !isUpdatingSelection else { return }
        let paths = Set(selectedItems.compactMap(\.itemPath))
        let indexes = Set(sections.enumerated().flatMap { section, entry in
            entry.items.enumerated().compactMap { index, item in
                item.itemPath.map(paths.contains) == true ? IndexPath(item: index, section: section) : nil
            }
        })
        if indexes != collection.selectionIndexPaths {
            isUpdatingSelection = true
            collection.selectionIndexPaths = indexes
            if !isDraggingSelection, let index = indexes.min(), !collection.indexPathsForVisibleItems().contains(index) {
                collection.scrollToItems(at: [index], scrollPosition: .nearestVerticalEdge)
            }
            isUpdatingSelection = false
        }
        refreshSelectionCheckboxes()
    }

    override func refreshSelectionCheckboxes() {
        guard mode != .list else { super.refreshSelectionCheckboxes(); return }
        for index in collection.indexPathsForVisibleItems() {
            (collection.item(at: index) as? Tile)?.surface.needsDisplay = true
        }
    }

    private func item(at path: IndexPath) -> ListedItem? {
        guard sections.indices.contains(path.section), sections[path.section].items.indices.contains(path.item) else { return nil }
        return sections[path.section].items[path.item]
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].items.count
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        updateModelSelection()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        updateModelSelection()
    }

    private func updateModelSelection() {
        guard !isUpdatingSelection else { return }
        commandsViewModel.setSelection(collection.selectionIndexPaths.compactMap(item(at:)))
    }

    func collectionView(
        _ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> NSSize {
        NSSize(width: collectionView.bounds.width, height: sections[section].title == nil ? 0 : sections[section].headerHeight)
    }

    func collectionView(
        _ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
        at indexPath: IndexPath
    ) -> NSView {
        let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: Self.group, for: indexPath)
        view.subviews.forEach { $0.removeFromSuperview() }
        view.fill(with: groupHeader(sections[indexPath.section], leading: Self.sectionInset))
        return view
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        Self.pasteboardWriter(for: item(at: indexPath))
    }

    func collectionView(
        _ collectionView: NSCollectionView, validateDrop info: any NSDraggingInfo,
        proposedIndexPath indexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
        dropOperation proposedOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>
    ) -> NSDragOperation {
        let point = collectionView.convert(info.draggingLocation, from: nil)
        let path = collectionView.indexPathForItem(at: point)
        let folder = path.flatMap(item(at:)).flatMap(dropFolder)
        if folder != nil, let path {
            indexPath.pointee = path as NSIndexPath
            proposedOperation.pointee = .on
        } else {
            proposedOperation.pointee = .before
        }
        return dropOperation(info, into: folder)
    }

    func collectionView(
        _ collectionView: NSCollectionView, acceptDrop info: any NSDraggingInfo,
        indexPath: IndexPath, dropOperation operation: NSCollectionView.DropOperation
    ) -> Bool {
        acceptDrop(info, into: operation == .on ? item(at: indexPath).flatMap(dropFolder) : nil)
    }

    override func startRename() {
        if mode == .list { super.startRename(); return }
        guard selectedItems.count == 1, let item = selectedItems.first,
              let index = collection.selectionIndexPaths.first else { return }
        collection.scrollToItems(at: [index], scrollPosition: .nearestVerticalEdge)
        collection.layoutSubtreeIfNeeded()
        guard let view = collection.item(at: index)?.view, let field = renameLabel(in: view) else { return }
        beginRename(item, replacing: field)
    }

    // Three lines of 12 pt text, as upstream's 60 pt name area holds three lines of 14 pt.
    nonisolated private static let gridLabelHeight: CGFloat = 46

    // Upstream GridViewBrowserTemplate sizes the icon to the item width less its 12 pt PictureBorder margins.
    // macOS: upstream centres that icon in an item-width square; Finder's icon view instead puts a 4 pt highlight
    // around the icon and 4 pt above the name. Items are at least one icon plus 48 pt apart (with the collection's
    // 4 pt spacing).
    nonisolated static func gridItemMetrics(
        itemWidth: CGFloat, iconSize: CGFloat, available: CGFloat
    ) -> (icon: CGFloat, box: CGFloat, width: CGFloat, height: CGFloat) {
        let icon = max(16, min(itemWidth - 24, iconSize, available - 44))
        // Upstream's item width still sets the spacing, so sizes that share a 128 pt icon stay distinct steps.
        return (icon, icon + 8, max(icon + 44, min(itemWidth, available)), icon + 8 + 4 + gridLabelHeight)
    }

    private func gridItemMetrics(available: CGFloat) -> (icon: CGFloat, box: CGFloat, width: CGFloat, height: CGFloat) {
        Self.gridItemMetrics(itemWidth: LayoutSizeKindHelper.getGridViewItemWidth(GridViewSizeKind(rawValue: zoomSize)!), iconSize: itemIconSize, available: available)
    }

    private var cardsSize: CardsViewSizeKind { CardsViewSizeKind(rawValue: zoomSize)! }

    private var cardDimensions: (image: NSSize, details: NSSize) {
        switch cardsSize {
        case .small: (NSSize(width: 104, height: 104), NSSize(width: 196, height: 104))
        case .medium: (NSSize(width: 240, height: 96), NSSize(width: 240, height: 144))
        case .large: (NSSize(width: 280, height: 128), NSSize(width: 280, height: 144))
        case .extraLarge: (NSSize(width: 320, height: 160), NSSize(width: 320, height: 128))
        }
    }

    func collectionView(
        _ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> NSSize {
        let available = max(1, collectionView.bounds.width - 16)
        if mode == .grid {
            let metrics = gridItemMetrics(available: available)
            return NSSize(width: metrics.width, height: metrics.height)
        }
        let card = cardDimensions
        return cardsSize == .small
            ? NSSize(width: min(available, card.image.width + card.details.width), height: card.details.height)
            : NSSize(width: min(available, card.details.width), height: card.image.height + card.details.height)
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tile = collectionView.makeItem(withIdentifier: Self.tile, for: indexPath) as! Tile
        guard let item = item(at: indexPath) else { return tile }
        tile.surface.subviews.filter { $0 !== tile.surface.checkbox }.forEach { $0.removeFromSuperview() }
        tile.surface.card = mode == .cards
        tile.surface.toolTip = item.itemTooltipText
        tile.view.setAccessibilityLabel(item.name)
        let label = fileLabel(item.name ?? "", tooltip: item.itemTooltipText)
        label.identifier = Self.itemNameIdentifier
        label.alphaValue = item.opacity
        label.wantsLayer = true
        label.layer?.cornerRadius = 4
        let surface = tile.surface
        surface.page = self
        surface.item = item
        surface.title = label
        if mode == .grid {
            let metrics = gridItemMetrics(available: max(1, collection.bounds.width - 16))
            let box = iconBox(item, size: metrics.icon)
            surface.iconBox = box
            // macOS: Finder's 12 pt icon view label.
            label.font = fileFont(.systemFont(ofSize: 12))
            label.alignment = .center
            label.maximumNumberOfLines = 3
            label.cell?.wraps = true
            label.preferredMaxLayoutWidth = metrics.width - 4
            for view in [box, label] {
                surface.addSubview(view, positioned: .below, relativeTo: surface.checkbox)
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            NSLayoutConstraint.activate([
                box.topAnchor.constraint(equalTo: surface.topAnchor),
                box.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
                box.widthAnchor.constraint(equalToConstant: metrics.box),
                box.heightAnchor.constraint(equalToConstant: metrics.box),
                // The name hugs its text so the selection pill does too.
                label.topAnchor.constraint(equalTo: box.bottomAnchor, constant: 4),
                label.centerXAnchor.constraint(equalTo: surface.centerXAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: surface.widthAnchor, constant: -4)
            ])
            return tile
        }
        let dimensions = cardDimensions
        let horizontal = cardsSize == .small
        let preview = iconBox(item, size: itemIconSize)
        surface.iconBox = preview
        label.font = fileFont(.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold))
        label.maximumNumberOfLines = cardsSize == .extraLarge ? 1 : 2
        label.cell?.wraps = label.maximumNumberOfLines > 1
        label.preferredMaxLayoutWidth = dimensions.details.width - 24
        let contextual = horizontal ? nil : item.contextualProperty ?? item.itemDateModified
        let top = detailsStack([label, captionLabel(item.itemType)])
        let bottom = detailsStack([captionLabel(contextual), captionLabel(item.fileSize)])
        let details = NSView()
        for view in [preview, details] {
            surface.addSubview(view, positioned: .below, relativeTo: surface.checkbox)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        for view in [top, bottom] {
            details.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            preview.topAnchor.constraint(equalTo: surface.topAnchor),
            details.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            details.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            horizontal ? preview.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
                : preview.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            horizontal ? details.topAnchor.constraint(equalTo: surface.topAnchor)
                : details.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            horizontal ? details.leadingAnchor.constraint(equalTo: preview.trailingAnchor)
                : details.topAnchor.constraint(equalTo: preview.bottomAnchor),
            horizontal ? preview.widthAnchor.constraint(equalToConstant: dimensions.image.width)
                : preview.heightAnchor.constraint(equalToConstant: dimensions.image.height),
            top.topAnchor.constraint(equalTo: details.topAnchor, constant: 4),
            top.leadingAnchor.constraint(equalTo: details.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: details.trailingAnchor, constant: -12),
            bottom.leadingAnchor.constraint(equalTo: details.leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: details.trailingAnchor, constant: -12),
            // Upstream keeps a 16 pt tag row and 4 pt spacing below the size.
            bottom.bottomAnchor.constraint(equalTo: details.bottomAnchor, constant: -24)
        ])
        return tile
    }

    private func captionLabel(_ value: String?) -> NSTextField? {
        guard let value, !value.isEmpty else { return nil }
        let field = fileLabel(value)
        field.textColor = .secondaryLabelColor
        field.font = fileFont(.systemFont(ofSize: NSFont.smallSystemFontSize))
        return field
    }

    private func detailsStack(_ views: [NSView?]) -> NSStackView {
        let stack = NSStackView(views: views.compactMap(\.self))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        return stack
    }

    private func iconBox(_ item: ListedItem, size: CGFloat) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.borderWidth = 0
        box.titlePosition = .noTitle
        box.contentViewMargins = .zero
        // macOS: the rounded highlight Finder draws behind a selected icon.
        box.cornerRadius = 8
        guard let icon = fileIcon(item, size: size), let content = box.contentView else { return box }
        // GridViewThumbnailCornerRadius
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 2
        icon.layer?.masksToBounds = true
        content.addSubview(icon)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        return box
    }
}
