// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

public struct BreadcrumbBarItemClickedEventArgs {
    public let item: BreadcrumbBarItem
    public let index: Int
    public let isRootItem: Bool
    public let pointerEvent: NSEvent?
}

public struct BreadcrumbBarItemDropDownFlyoutEventArgs {
    public let flyout: NSMenu
    public let item: BreadcrumbBarItem?
    public let index: Int
    public let isRootItem: Bool
}

public final class BreadcrumbBar: NSView {
    public var rootItem: BreadcrumbBarItem? { didSet { replaceItem(oldValue, with: rootItem, index: -1) } }
    public var itemsSource: [BreadcrumbBarItem] = [] {
        didSet {
            oldValue.forEach { replaceItem($0, with: nil, index: -1) }
            for (index, item) in itemsSource.enumerated() {
                item.isLastItem = index == itemsSource.count - 1
                replaceItem(nil, with: item, index: index)
            }
        }
    }
    public var ellipsisButtonToolTip: String = String(localized: "Show enclosing folders") {
        didSet { ellipsis.title = ellipsisButtonToolTip }
    }
    public var rootItemToolTip: String? { didSet { rootItem?.itemToolTip = rootItemToolTip } }
    public var rootItemChevronToolTip: String? { didSet { rootItem?.chevronToolTip = rootItemChevronToolTip } }
    public var itemClicked: ((BreadcrumbBarItemClickedEventArgs) -> Void)?
    public var itemDropDownFlyoutOpening: ((BreadcrumbBarItemDropDownFlyoutEventArgs) -> Void)?
    public var itemDropDownFlyoutClosed: ((BreadcrumbBarItemDropDownFlyoutEventArgs) -> Void)?
    public var emptySpaceClicked: (() -> Void)?

    public private(set) var indexAfterEllipsis = 0
    public var visibleItemsCount: Int { itemsSource.count - indexAfterEllipsis }
    public var ellipsisIsRendered: Bool { indexAfterEllipsis > 0 }

    private let ellipsis = BreadcrumbBarItem(title: String(localized: "Show enclosing folders"))

    public init(accessibilityLabel: String = String(localized: "Path")) {
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilityLabel)
        ellipsis.isEllipsis = true
        ellipsis.itemClicked = { [weak self] _ in self?.openEllipsis() }
        addSubview(ellipsis)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var intrinsicContentSize: NSSize { .init(width: 120, height: 34) }

    public override func mouseDown(with event: NSEvent) {
        if let emptySpaceClicked { emptySpaceClicked() } else { super.mouseDown(with: event) }
    }

    public override func layout() {
        super.layout()
        let y = (bounds.height - 32) / 2
        var x: CGFloat = 0
        if let rootItem {
            let width = min(bounds.width, rootItem.intrinsicContentSize.width)
            rootItem.frame = NSRect(x: x, y: y, width: width, height: 32)
            x += width
        }

        let widths = itemsSource.map { $0.intrinsicContentSize.width + 2 }
        var available = max(0, bounds.width - x)
        indexAfterEllipsis = 0
        if widths.reduce(0, +) > available, !widths.isEmpty {
            let ellipsisWidth = min(available, ellipsis.intrinsicContentSize.width + 2)
            ellipsis.frame = NSRect(x: x + 2, y: y, width: max(0, ellipsisWidth - 2), height: 32)
            x += ellipsisWidth
            available -= ellipsisWidth
            var tailWidth: CGFloat = 0
            indexAfterEllipsis = widths.count
            for index in widths.indices.reversed() {
                if tailWidth + widths[index] > available { break }
                tailWidth += widths[index]
                indexAfterEllipsis = index
            }
            if indexAfterEllipsis == widths.count, available >= 18 {
                indexAfterEllipsis -= 1
            }
        }
        ellipsis.isHidden = !ellipsisIsRendered

        for (index, item) in itemsSource.enumerated() {
            item.isHidden = index < indexAfterEllipsis
            if !item.isHidden {
                let width = min(widths[index], max(0, bounds.width - x))
                item.frame = NSRect(x: x + 2, y: y, width: max(0, width - 2), height: 32)
                x += width
            }
        }
    }

    private func replaceItem(_ old: BreadcrumbBarItem?, with item: BreadcrumbBarItem?, index: Int) {
        old?.removeFromSuperview()
        old?.itemClicked = nil
        old?.chevronClicked = nil
        needsLayout = true
        guard let item else { return }
        let root = index == -1
        item.isRootItem = root
        if root {
            if let rootItemToolTip { item.itemToolTip = rootItemToolTip }
            if let rootItemChevronToolTip { item.chevronToolTip = rootItemChevronToolTip }
        }
        item.itemClicked = { [weak self, weak item] event in
            guard let item else { return }
            self?.itemClicked?(.init(item: item, index: index, isRootItem: root, pointerEvent: event))
        }
        item.chevronClicked = { [weak self, weak item] in
            guard let item else { return }
            self?.openChevron(for: item, index: index, root: root)
        }
        addSubview(item)
    }

    private func openChevron(for item: BreadcrumbBarItem, index: Int, root: Bool) {
        let menu = NSMenu(title: item.chevronButton.label)
        let args = BreadcrumbBarItemDropDownFlyoutEventArgs(flyout: menu, item: item, index: index, isRootItem: root)
        itemDropDownFlyoutOpening?(args)
        if menu.numberOfItems > 0 {
            item.chevronButton.symbolName = "chevron.down"
            // macOS: WinUI's chevron MenuFlyout -> an AppKit NSMenu with system tracking and keyboard navigation.
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: item.chevronButton.bounds.maxY), in: item.chevronButton)
            item.chevronButton.symbolName = "chevron.right"
        }
        itemDropDownFlyoutClosed?(args)
    }

    private func openEllipsis() {
        let menu = NSMenu(title: ellipsisButtonToolTip)
        menu.autoenablesItems = false
        for index in itemsSource.indices.prefix(indexAfterEllipsis).reversed() {
            let crumb = itemsSource[index]
            let entry = NSMenuItem(title: crumb.title, action: #selector(chooseOverflowItem(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = crumb
            entry.isEnabled = crumb.isEnabled
            menu.addItem(entry)
        }
        let args = BreadcrumbBarItemDropDownFlyoutEventArgs(flyout: menu, item: nil, index: -1, isRootItem: false)
        itemDropDownFlyoutOpening?(args)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: ellipsis.contentButton.bounds.maxY), in: ellipsis.contentButton)
        itemDropDownFlyoutClosed?(args)
    }

    @objc private func chooseOverflowItem(_ sender: NSMenuItem) {
        (sender.representedObject as? BreadcrumbBarItem)?.itemClicked?(NSApp.currentEvent)
    }
}
