// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

// macOS: CommunityToolkit SettingsCard -> an AppKit row with the toolkit's metrics (16pt padding, 20pt header icon,
// 68pt minimum height, 4pt corners) on the flat card brushes. Liquid Glass stays off: cards are content, not chrome.
@MainActor
class SettingsCard: NSView {
    enum Placement { case standalone, expanderHeader, expanderItem }

    let header: String
    let content: NSView?
    var placement = Placement.standalone { didSet { applyPlacement() } }
    var onClick: (() -> Void)? { didSet { updateActionIcon() } }
    var actionIconName = "chevron.right" { didSet { updateActionIcon() } }
    var isEnabled = true {
        didSet {
            (content as? NSControl)?.isEnabled = isEnabled
            headerLabel.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        }
    }
    var descriptionText: String? { didSet { updateDescription() } }

    private let headerLabel: NSTextField
    private let descriptionLabel = NSTextField(labelWithString: "")
    private let actionIcon = NSImageView()
    private let row = NSStackView()
    private var minHeight: NSLayoutConstraint!

    init(header: String, description: String? = nil, icon: NSView? = nil, content: NSView? = nil) {
        self.header = header
        self.content = content
        headerLabel = NSTextField(labelWithString: header)
        super.init(frame: .zero)

        headerLabel.font = .systemFont(ofSize: 14)
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.toolTip = header
        // Descriptions can be file paths (background image), so keep both ends visible.
        descriptionLabel.lineBreakMode = .byTruncatingMiddle
        descriptionLabel.font = .systemFont(ofSize: 12)
        descriptionLabel.textColor = App.brush("TextFillColorSecondaryBrush")
        let text = NSStackView(views: [headerLabel, descriptionLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0
        // The text column takes the free width, which pushes the control to the trailing edge.
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for label in [headerLabel, descriptionLabel] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }

        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 24
        if let icon {
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20)])
            row.addArrangedSubview(icon)
            row.setCustomSpacing(20, after: icon)
        }
        row.addArrangedSubview(text)
        if let content {
            content.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            content.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(content)
        }
        actionIcon.contentTintColor = .secondaryLabelColor
        actionIcon.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        row.addArrangedSubview(actionIcon)
        if let content { row.setCustomSpacing(14, after: content) }
        updateActionIcon()
        // Observers do not run for assignments inside init, so apply the description directly.
        descriptionText = description
        updateDescription()

        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: 68)
        minHeight.isActive = true
        applyPlacement()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(header)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private var rowConstraints: [NSLayoutConstraint] = []

    private func applyPlacement() {
        // DefaultSettingsExpanderItemStyle: 58,8,44,8 padding and 52pt rows, so item text lines up with the header text.
        let insets = placement == .expanderItem ? NSEdgeInsets(top: 8, left: 58, bottom: 8, right: 44)
            : NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        NSLayoutConstraint.deactivate(rowConstraints)
        rowConstraints = [
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: insets.top),
            row.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -insets.bottom),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ]
        NSLayoutConstraint.activate(rowConstraints)
        minHeight.constant = placement == .expanderItem ? 52 : 68
        needsDisplay = true
    }

    private func updateDescription() {
        descriptionLabel.stringValue = descriptionText ?? ""
        descriptionLabel.toolTip = descriptionText
        descriptionLabel.isHidden = descriptionText?.isEmpty ?? true
    }

    private func updateActionIcon() {
        actionIcon.isHidden = onClick == nil
        actionIcon.image = NSImage(systemSymbolName: actionIconName, accessibilityDescription: nil)
        setAccessibilityRole(onClick == nil ? .group : .button)
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        switch placement {
        case .standalone:
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            App.brush("CardBackgroundFillColorDefaultBrush").setFill()
            path.fill()
            App.brush("CardStrokeColorDefaultBrush").setStroke()
            path.stroke()
        case .expanderItem:
            App.brush("CardStrokeColorDefaultBrush").setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        case .expanderHeader:
            break
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // Clicks on the text or icon belong to the card; clicks on its control stay with the control.
        guard onClick != nil, let hit, hit !== self else { return hit }
        if let content, hit === content || hit.isDescendant(of: content) { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        if onClick == nil { super.mouseDown(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick, isEnabled else { return false }
        onClick()
        return true
    }
}

// macOS: CommunityToolkit SettingsExpander -> a header card that toggles a body of item rows. The items stay in
// `items` while collapsed, as upstream's Items do, so the settings search can find them.
@MainActor
final class SettingsExpander: NSView {
    let card: SettingsCard
    let items: [SettingsCard]
    var header: String { card.header }
    var isExpanded: Bool { didSet { update() } }
    var isItemsHeaderVisible = true { didSet { itemsHeaderHost?.isHidden = !isItemsHeaderVisible } }

    private let body = NSStackView()
    private var itemsHeaderHost: NSView?

    init(header: String, description: String? = nil, icon: NSView? = nil, content: NSView? = nil,
         itemsHeader: NSView? = nil, items: [SettingsCard] = [], isExpanded: Bool = false) {
        card = SettingsCard(header: header, description: description, icon: icon, content: content)
        self.items = items
        self.isExpanded = isExpanded
        super.init(frame: .zero)

        card.placement = .expanderHeader
        card.onClick = { [weak self] in self?.isExpanded.toggle() }
        body.orientation = .vertical
        body.spacing = 0
        if let itemsHeader {
            // Both upstream ItemsHeaders sit in an 8pt-padded CardBackgroundFillColorDefaultBrush grid.
            let host = FillView(brush: "CardBackgroundFillColorDefaultBrush")
            host.fill(with: itemsHeader, insets: .init(top: 8, left: 8, bottom: 8, right: 8))
            body.addArrangedSubview(host)
            itemsHeaderHost = host
        }
        for item in items {
            item.placement = .expanderItem
            body.addArrangedSubview(item)
        }
        for view in body.arrangedSubviews { view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true }

        let stack = NSStackView(views: [card, body])
        stack.orientation = .vertical
        stack.spacing = 0
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        fill(with: stack, insets: .init(top: 1, left: 1, bottom: 1, right: 1))
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func update() {
        body.isHidden = !isExpanded
        card.actionIconName = isExpanded ? "chevron.up" : "chevron.down"
        card.setAccessibilityExpanded(isExpanded)
        needsDisplay = true
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        App.brush("CardBackgroundFillColorDefaultBrush").setFill()
        bounds.fill()
        if isExpanded {
            App.brush("CardBackgroundFillColorSecondaryBrush").setFill()
            NSRect(x: 0, y: card.frame.maxY, width: bounds.width, height: bounds.height - card.frame.maxY).fill()
            App.brush("CardStrokeColorDefaultBrush").setFill()
            NSRect(x: 0, y: card.frame.maxY, width: bounds.width, height: 1).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        App.brush("CardStrokeColorDefaultBrush").setStroke()
        path.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class FillView: NSView {
    private let brush: String

    init(brush: String) {
        self.brush = brush
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ dirtyRect: NSRect) {
        App.brush(brush).setFill()
        bounds.fill()
    }
}

// Settings card header icons: Segoe Fluent glyphs become SF Symbols, PathIcon data renders through ThemedIcon.
@MainActor
enum SettingsIcon {
    static func symbol(_ name: String) -> NSView {
        let view = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage())
        view.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        view.contentTintColor = .labelColor
        return view
    }

    static func path(_ data: String) -> NSView {
        let icon = ThemedIcon()
        icon.iconType = .outline
        icon.iconSize = 20
        icon.outlineIconData = data
        return icon
    }
}

// macOS: x:Bind two-way bindings -> controls that write through key paths and re-read on every view-model change.
@MainActor
final class SettingsBindings {
    private final class Action: NSObject {
        let handler: () -> Void
        init(_ handler: @escaping () -> Void) { self.handler = handler }
        @objc func invoke(_ sender: Any?) { handler() }
    }

    private var refreshers: [() -> Void] = []
    private var actions: [Action] = []

    func refresh() { refreshers.forEach { $0() } }

    func observe(_ update: @escaping () -> Void) {
        refreshers.append(update)
        update()
    }

    func onAction(_ target: NSControl, _ handler: @escaping () -> Void) {
        let action = Action(handler)
        actions.append(action)
        target.target = action
        target.action = #selector(Action.invoke(_:))
    }

    func menuItem(_ title: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let action = Action(handler)
        actions.append(action)
        let item = NSMenuItem(title: title, action: #selector(Action.invoke(_:)), keyEquivalent: "")
        item.target = action
        return item
    }

    func toggle<VM: AnyObject>(_ viewModel: VM, _ keyPath: ReferenceWritableKeyPath<VM, Bool>, label: String) -> NSSwitch {
        let control = NSSwitch()
        control.setAccessibilityLabel(label)
        onAction(control) { [weak control] in
            if let control { viewModel[keyPath: keyPath] = control.state == .on }
        }
        observe { [weak control] in control?.state = viewModel[keyPath: keyPath] ? .on : .off }
        return control
    }

    func popup<VM: AnyObject>(_ viewModel: VM, items: [String], index keyPath: ReferenceWritableKeyPath<VM, Int>,
                              label: String) -> NSPopUpButton {
        let control = popup(items, label: label)
        onAction(control) { [weak control] in
            if let control { viewModel[keyPath: keyPath] = control.indexOfSelectedItem }
        }
        observe { [weak control] in control?.selectItem(at: viewModel[keyPath: keyPath]) }
        return control
    }

    func popup<VM: AnyObject>(_ viewModel: VM, items: [String], selection keyPath: ReferenceWritableKeyPath<VM, String>,
                              label: String) -> NSPopUpButton {
        let control = popup(items, label: label)
        onAction(control) { [weak control] in
            if let title = control?.titleOfSelectedItem { viewModel[keyPath: keyPath] = title }
        }
        observe { [weak control] in control?.selectItem(withTitle: viewModel[keyPath: keyPath]) }
        return control
    }

    // addItems(withTitles:) drops duplicate titles; add menu items directly so indexes match the source list.
    private func popup(_ items: [String], label: String) -> NSPopUpButton {
        let control = NSPopUpButton(frame: .zero, pullsDown: false)
        for item in items { control.menu?.addItem(withTitle: item, action: nil, keyEquivalent: "") }
        control.setAccessibilityLabel(label)
        return control
    }
}

// The StackPanel every upstream settings page uses: 4pt spacing, a subtitle title and 16pt section headers.
@MainActor
enum SettingsPageLayout {
    static func title(_ text: String) -> NSView {
        label(text, font: .systemFont(ofSize: 20, weight: .semibold), insets: .init(top: 0, left: 0, bottom: 12, right: 0))
    }

    static func section(_ text: String) -> NSView {
        label(text, font: .systemFont(ofSize: 16, weight: .medium), insets: .init(top: 16, left: 0, bottom: 4, right: 0))
    }

    static func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private static func label(_ text: String, font: NSFont, insets: NSEdgeInsets) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        let host = NSView()
        host.fill(with: label, insets: insets)
        return host
    }
}
