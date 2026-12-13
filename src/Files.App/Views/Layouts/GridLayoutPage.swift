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
            return accepted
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

    private final class TileSurface: NSView {
        var card = false { didSet { needsDisplay = true } }
        var selected = false { didSet { needsDisplay = true } }
        var highlighted = false { didSet { needsDisplay = true } }
        private var hovered = false

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            if selected || highlighted {
                NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
                path.fill()
                NSColor.controlAccentColor.setStroke()
                path.stroke()
            } else if card || hovered {
                App.brush("App.Theme.CardBackgroundFillColorTertiaryBrush").setFill()
                path.fill()
                if card {
                    App.brush("CardStrokeColorDefaultBrush").setStroke()
                    path.stroke()
                }
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

    private static let tile = NSUserInterfaceItemIdentifier("GridLayoutItem")
    private static let group = NSUserInterfaceItemIdentifier("GridLayoutGroup")
    private let collection = CollectionView()
    private let mode: LayoutTypes
    private var settingsChanges: AnyCancellable?
    private var settings: any ILayoutSettingsService { commandsViewModel.layoutSettings }

    override var rowHeight: CGFloat { LayoutSizeKindHelper.getListViewRowHeight(settings.listViewSize) }
    override var itemIconSize: CGFloat { LayoutSizeKindHelper.getIconSize(mode, settings: settings) }

    override init(_ arguments: BaseShellPage.NavigationArguments) {
        mode = arguments.associatedTabInstance.displayedLayoutType
        super.init(arguments)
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
            layout.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
            collection.frame = scrollView.contentView.bounds
            collection.autoresizingMask = .width
            collection.collectionViewLayout = layout
            collection.backgroundColors = [.clear]
            collection.isSelectable = true
            collection.allowsMultipleSelection = true
            collection.allowsEmptySelection = true
            collection.focusRingType = .default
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
        settingsChanges = settings.propertyChanged.sink { [weak self] key in
            if ["ListViewSize", "CardsViewSize", "GridViewSize"].contains(key) { self?.reloadItems() }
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
        guard indexes != collection.selectionIndexPaths else { return }
        isUpdatingSelection = true
        collection.selectionIndexPaths = indexes
        if !isDraggingSelection, let index = indexes.min(), !collection.indexPathsForVisibleItems().contains(index) {
            collection.scrollToItems(at: [index], scrollPosition: .nearestVerticalEdge)
        }
        isUpdatingSelection = false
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
        view.fill(with: groupHeader(sections[indexPath.section]))
        return view
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        pasteboardWriter(for: item(at: indexPath))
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

    private var cardDimensions: (image: NSSize, details: NSSize) {
        switch settings.cardsViewSize {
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
            let width = min(available, LayoutSizeKindHelper.getGridViewItemWidth(settings.gridViewSize))
            return NSSize(width: width, height: width + 68)
        }
        let card = cardDimensions
        return settings.cardsViewSize == .small
            ? NSSize(width: min(available, card.image.width + card.details.width), height: card.details.height)
            : NSSize(width: min(available, card.details.width), height: card.image.height + card.details.height)
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tile = collectionView.makeItem(withIdentifier: Self.tile, for: indexPath) as! Tile
        guard let item = item(at: indexPath) else { return tile }
        tile.surface.subviews.forEach { $0.removeFromSuperview() }
        tile.surface.card = mode == .cards
        tile.surface.toolTip = item.itemTooltipText
        tile.view.setAccessibilityLabel(item.name)
        let label = fileLabel(item.name ?? "", tooltip: item.itemTooltipText)
        label.identifier = Self.itemNameIdentifier
        label.alphaValue = item.opacity
        if mode == .grid {
            let width = LayoutSizeKindHelper.getGridViewItemWidth(settings.gridViewSize)
            let box = iconBox(item, height: width, size: min(width - 24, itemIconSize))
            label.alignment = .center
            label.maximumNumberOfLines = 3
            label.cell?.wraps = true
            let stack = NSStackView(views: [box, label, NSView()])
            stack.orientation = .vertical
            stack.alignment = .width
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 8, right: 4)
            tile.surface.fill(with: stack)
        } else {
            let dimensions = cardDimensions
            let isSmall = settings.cardsViewSize == .small
            let box = iconBox(item, height: dimensions.image.height, size: itemIconSize)
            label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            label.maximumNumberOfLines = settings.cardsViewSize == .extraLarge ? 1 : 2
            label.cell?.wraps = label.maximumNumberOfLines > 1
            let metadata = fileLabel(item.itemType ?? "")
            metadata.textColor = App.brush("TextFillColorSecondaryBrush")
            metadata.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            let details = NSStackView(views: [label, metadata, NSView()])
            details.orientation = .vertical
            details.alignment = .width
            details.spacing = 4
            details.edgeInsets = NSEdgeInsets(top: 4, left: 12, bottom: 4, right: 12)
            if let size = item.fileSize {
                details.addArrangedSubview(fileLabel(size))
            }
            if !isSmall, let contextual = item.contextualProperty ?? item.itemDateModified {
                details.addArrangedSubview(fileLabel(contextual))
            }
            let stack = NSStackView(views: [box, details])
            stack.orientation = isSmall ? .horizontal : .vertical
            stack.alignment = isSmall ? .height : .width
            stack.spacing = 0
            if isSmall { box.widthAnchor.constraint(equalToConstant: dimensions.image.width).isActive = true }
            tile.surface.fill(with: stack)
        }
        return tile
    }

    private func iconBox(_ item: ListedItem, height: CGFloat, size: CGFloat) -> NSView {
        let box = NSView()
        box.heightAnchor.constraint(equalToConstant: height).isActive = true
        guard let icon = fileIcon(item, size: size) else { return box }
        box.addSubview(icon)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        return box
    }
}
