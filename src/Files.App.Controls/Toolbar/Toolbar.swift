// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

public final class Toolbar: NSView {
    public var toolbarSize: ToolbarSizes = .medium { didSet { rebuild() } }
    public var labelMode: ToolbarLabelMode = .iconsOnly { didSet { rebuild() } }
    public var items: [ToolbarItem] = [] { didSet { reloadItems() } }
    public var backgroundBrush: NSColor? { didSet { needsDisplay = true } }
    public var borderBrush: NSColor? { didSet { needsDisplay = true } }

    private let content = NSView()
    private let overflow: ToolbarFlyoutButton
    private let overflowSeparator = ToolbarSeparator()
    private var itemViews: [(ToolbarItem, NSView)] = []
    private var overflowItems: [ToolbarItem] = []
    private var observations: Set<AnyCancellable> = []
    private let spacing: CGFloat = 4
    private let padding: CGFloat = 4

    public init(
        accessibilityLabel: String = String(localized: "Toolbar"),
        overflowLabel: String = String(localized: "More commands")
    ) {
        overflow = ToolbarFlyoutButton(label: overflowLabel, themedIcon: "App.ThemedIcons.More")
        super.init(frame: .zero)
        addSubview(content)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(accessibilityLabel)
        overflow.showsLabel = false
        overflow.trailingSymbolName = nil
        overflow.minimumSize = .init(width: 40, height: 32)
        overflow.flyout = { [weak self] in
            guard let self else { return nil }
            return self.menu(for: self.overflowItems, title: overflowLabel)
        }
        content.addSubview(overflowSeparator)
        content.addSubview(overflow)
        overflow.isHidden = true
        overflowSeparator.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var intrinsicContentSize: NSSize {
        .init(width: NSView.noIntrinsicMetric, height: toolbarSize.buttonSize.height + 2 * padding)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        // Upstream's toolbar is a flat card: App.Theme.Toolbar.BackgroundBrush inside a 1 px CardStroke, radius 8.
        // macOS: the card is drawn only for brushes a caller sets, so by default the row sits on the window surface
        // as an AppKit toolbar does.
        if let backgroundBrush {
            backgroundBrush.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        guard let borderBrush else { return }
        borderBrush.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8).stroke()
    }

    private func reloadItems() {
        observations.removeAll()
        var observed: Set<ObjectIdentifier> = []
        func observe(_ items: [ToolbarItem]) {
            for item in items where observed.insert(ObjectIdentifier(item)).inserted {
                item.changed.sink { [weak self] in self?.reloadItems() }.store(in: &observations)
                observe(item.subItems)
            }
        }
        observe(items)
        rebuild()
    }

    private func rebuild() {
        for (_, view) in itemViews { view.removeFromSuperview() }
        itemViews = items.filter { $0.itemType != .content || $0.content != nil }.map { item in
            let view = makeView(for: item)
            content.addSubview(view, positioned: .below, relativeTo: overflow)
            return (item, view)
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func configure(_ button: ToolbarButton, for item: ToolbarItem) {
        button.minimumSize = toolbarSize.buttonSize
        button.iconSize = item.iconSize
        // macOS: 13 pt labels, the AppKit toolbar and control text size, instead of WinUI's 14.
        button.font = .systemFont(ofSize: NSFont.systemFontSize)
        button.showsLabel = item.showsLabel ?? (labelMode != .iconsOnly || item.themedIcon == nil)
        if labelMode == .labelsOnly { button.themedIcon = nil }
        button.isEnabled = item.isEnabled
        button.content = item.content
        if let shortcut = item.keyboardAcceleratorTextOverride, !shortcut.isEmpty {
            button.toolTip = "\(item.label) (\(shortcut))"
        }
        button.click = { [weak self, weak item, weak button] in
            guard let item else { return }
            self?.invoke(item, from: button)
        }
    }

    private func makeView(for item: ToolbarItem) -> NSView {
        switch item.itemType {
        case .content:
            return item.content ?? ToolbarSeparator(frame: .zero)
        case .separator:
            return ToolbarSeparator(frame: .zero)
        case .splitButton:
            let view = ToolbarSplitButton(
                label: item.label, themedIcon: item.themedIcon,
                flyoutLabel: String(localized: "More options for \(item.label)")
            )
            configure(view.primaryButton, for: item)
            view.flyoutButton.minimumSize = .init(width: 16, height: toolbarSize.buttonSize.height)
            view.flyoutButton.isEnabled = item.isEnabled && !item.subItems.isEmpty
            view.flyoutButton.flyout = { [weak self, weak item] in
                guard let item else { return nil }
                return self?.menu(for: item.subItems, title: item.label)
            }
            return view
        case .flyoutButton:
            let view = ToolbarFlyoutButton(label: item.label, themedIcon: item.themedIcon)
            let click = view.click
            configure(view, for: item)
            view.click = click
            view.isEnabled = item.isEnabled && !item.subItems.isEmpty
            view.flyout = { [weak self, weak item] in
                guard let item else { return nil }
                return self?.menu(for: item.subItems, title: item.label)
            }
            return view
        case .button, .toggleButton, .radioButton:
            let button: ToolbarButton
            switch item.itemType {
            case .toggleButton: button = ToolbarToggleButton(label: item.label, themedIcon: item.themedIcon)
            case .radioButton: button = ToolbarRadioButton(label: item.label, themedIcon: item.themedIcon)
            default: button = ToolbarButton(label: item.label, themedIcon: item.themedIcon)
            }
            configure(button, for: item)
            button.allowsMixedState = item.itemType == .toggleButton
            button.state = item.isIndeterminate ? .mixed : (item.isChecked ? .on : .off)
            return button
        }
    }

    public override func layout() {
        super.layout()
        content.frame = bounds
        let available = max(0, bounds.width - 2 * padding)
        let overflowWidth = overflow.intrinsicContentSize.width
        let separatorWidth = overflowSeparator.intrinsicContentSize.width
        let widths = itemViews.map { _, view in
            max(0, view.intrinsicContentSize.width, view.fittingSize.width)
        }
        let candidates = itemViews.indices.filter { itemViews[$0].0.overflowBehavior != .always }
        var visible = Set(candidates)
        var hidden = Set(itemViews.indices.filter { itemViews[$0].0.overflowBehavior == .always })
        var requiredWidth = candidates.reduce(0) { $0 + widths[$1] + spacing }
        for index in candidates.reversed() where itemViews[index].0.overflowBehavior == .auto {
            let reserve = hidden.isEmpty ? 0 : overflowWidth + separatorWidth + spacing
            if requiredWidth - spacing + reserve <= available { break }
            requiredWidth -= widths[index] + spacing
            visible.remove(index)
            hidden.insert(index)
        }
        overflowItems = itemViews.indices.filter { hidden.contains($0) }.map { itemViews[$0].0 }
        let showOverflow = overflowItems.contains { $0.itemType != .separator }
        overflow.isHidden = !showOverflow
        overflowSeparator.isHidden = !showOverflow || visible.isEmpty

        var x = padding
        let height = max(0, bounds.height - 2 * padding)
        let itemHeight = min(height, toolbarSize.buttonSize.height)
        let right = max(padding, bounds.width - padding)
        let overflowX = max(padding, right - overflowWidth)
        let itemLimit = showOverflow ? max(padding, overflowX - (visible.isEmpty ? 0 : separatorWidth + 2 * spacing)) : right
        for index in itemViews.indices {
            let (item, view) = itemViews[index]
            if item.isTrailingAligned, visible.contains(index),
               index == itemViews.indices.first(where: { visible.contains($0) && itemViews[$0].0.isTrailingAligned }) {
                let remainingWidth = itemViews.indices.filter { $0 >= index && visible.contains($0) }
                    .reduce(CGFloat.zero) { $0 + widths[$1] + spacing } - spacing
                x = max(x, itemLimit - remainingWidth)
            }
            view.isHidden = !visible.contains(index)
            if !view.isHidden {
                let width = min(widths[index], max(0, itemLimit - x))
                view.frame = NSRect(x: x, y: (bounds.height - itemHeight) / 2, width: width, height: itemHeight)
                x += width + spacing
            }
        }
        overflow.frame = NSRect(
            x: overflowX, y: (bounds.height - itemHeight) / 2, width: max(0, right - overflowX), height: itemHeight
        )
        overflowSeparator.frame = NSRect(
            x: max(padding, overflowX - separatorWidth - spacing), y: (bounds.height - itemHeight) / 2,
            width: separatorWidth, height: itemHeight
        )
    }

    private func menu(for items: [ToolbarItem], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        for item in items {
            if item.itemType == .separator {
                if menu.numberOfItems > 0 && menu.items.last?.isSeparatorItem == false {
                    menu.addItem(.separator())
                }
                continue
            }
            if item.label.isEmpty { continue }
            let entry = menuItem(for: item)
            if !item.subItems.isEmpty {
                let submenu = self.menu(for: item.subItems, title: item.label)
                if item.itemType == .splitButton, item.command != nil {
                    submenu.insertItem(menuItem(for: item), at: 0)
                    if submenu.numberOfItems > 1 { submenu.insertItem(.separator(), at: 1) }
                }
                if submenu.numberOfItems > 0 { entry.submenu = submenu }
            }
            menu.addItem(entry)
        }
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
        return menu
    }

    private func menuItem(for item: ToolbarItem) -> NSMenuItem {
        let entry = NSMenuItem(title: item.label, action: #selector(invokeMenuItem(_:)), keyEquivalent: "")
        entry.target = self
        entry.representedObject = item
        entry.isEnabled = item.isEnabled && (item.command != nil || !item.subItems.isEmpty || item.itemType == .toggleButton || item.itemType == .radioButton)
        entry.state = item.isIndeterminate ? .mixed : (item.isChecked ? .on : .off)
        entry.toolTip = item.keyboardAcceleratorTextOverride
        // macOS: overflow and flyout menus show the same SF Symbols as the buttons, as AppKit menus do.
        if let key = item.themedIcon, labelMode != .labelsOnly,
           let symbol = ToolbarButton.systemSymbolName(forThemedIcon: key) {
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        } else if let key = item.themedIcon, labelMode != .labelsOnly {
            let icon = ThemedIcon(style: key)
            icon.appearance = effectiveAppearance
            icon.iconSize = item.iconSize
            icon.isEnabled = item.isEnabled
            entry.image = icon.makeImage()
        }
        return entry
    }

    @objc private func invokeMenuItem(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ToolbarItem else { return }
        invoke(item)
    }

    private func invoke(_ item: ToolbarItem, from sender: NSView? = nil) {
        guard item.isEnabled else { return }
        if item.itemType == .toggleButton {
            let checked = item.isIndeterminate || !item.isChecked
            item.isIndeterminate = false
            item.isChecked = checked
        } else if item.itemType == .radioButton {
            if let group = item.groupName {
                func clearGroup(in items: [ToolbarItem]) {
                    for other in items {
                        if other !== item, other.itemType == .radioButton, other.groupName == group {
                            other.isChecked = false
                        }
                        clearGroup(in: other.subItems)
                    }
                }
                clearGroup(in: items)
            }
            item.isChecked = true
        }
        // macOS: the clicked button goes along as the parameter so a command can anchor its UI to it, as Share does.
        item.command?(item.commandParameter ?? sender)
    }
}
