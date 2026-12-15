// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

// macOS: CommunityToolkit SettingsCard -> one row of a System Settings grouped form: a 13 pt title, an 11 pt secondary
// description, the control at the trailing edge and at least 40 pt of height. The SettingsGroup around the row draws the
// rounded fill and the separators, so a card draws nothing itself. Liquid Glass stays off: rows are content, not chrome.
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
            descriptionLabel.textColor = isEnabled ? .secondaryLabelColor : .disabledControlTextColor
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

        headerLabel.font = .systemFont(ofSize: 13)
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.toolTip = header
        // Descriptions can be file paths (background image), so keep both ends visible.
        descriptionLabel.lineBreakMode = .byTruncatingMiddle
        descriptionLabel.font = .systemFont(ofSize: 11)
        descriptionLabel.textColor = .secondaryLabelColor
        let text = NSStackView(views: [headerLabel, descriptionLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        // The text column takes the free width, which pushes the control to the trailing edge.
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for label in [headerLabel, descriptionLabel] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }

        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 16
        if let icon {
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20)])
            row.addArrangedSubview(icon)
            row.setCustomSpacing(8, after: icon)
        }
        row.addArrangedSubview(text)
        if let content {
            content.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            content.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(content)
            row.setCustomSpacing(8, after: content)
        }
        actionIcon.contentTintColor = .tertiaryLabelColor
        actionIcon.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        row.addArrangedSubview(actionIcon)
        updateActionIcon()
        // Observers do not run for assignments inside init, so apply the description directly.
        descriptionText = description
        updateDescription()

        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        minHeight.isActive = true
        applyPlacement()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(header)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private var rowConstraints: [NSLayoutConstraint] = []

    // A nested row's text lines up with its header's text (10 pt inset, 20 pt icon, 8 pt gap); every control ends 10 pt
    // from the group's edge, as in System Settings.
    private func applyPlacement() {
        let insets = placement == .expanderItem ? NSEdgeInsets(top: 6, left: 38, bottom: 6, right: 10)
            : NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        NSLayoutConstraint.deactivate(rowConstraints)
        rowConstraints = [
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            row.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: insets.top),
            row.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -insets.bottom),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ]
        NSLayoutConstraint.activate(rowConstraints)
        minHeight.constant = placement == .expanderItem ? 36 : 40
    }

    // The expander header puts its disclosure button where the action icon would be.
    func addAccessory(_ view: NSView) {
        actionIconName = ""
        row.addArrangedSubview(view)
    }

    private func updateDescription() {
        descriptionLabel.stringValue = descriptionText ?? ""
        descriptionLabel.toolTip = descriptionText
        descriptionLabel.isHidden = descriptionText?.isEmpty ?? true
    }

    private func updateActionIcon() {
        actionIcon.isHidden = onClick == nil || actionIconName.isEmpty
        actionIcon.image = actionIconName.isEmpty ? nil : NSImage(systemSymbolName: actionIconName, accessibilityDescription: nil)
        setAccessibilityRole(onClick == nil ? .group : .button)
    }

    override var isFlipped: Bool { true }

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

    // Clickable rows join the key view loop when Full Keyboard Access is on, as buttons do.
    override var acceptsFirstResponder: Bool { onClick != nil && isEnabled }
    override var canBecomeKeyView: Bool { acceptsFirstResponder && NSApp.isFullKeyboardAccessEnabled }

    override func keyDown(with event: NSEvent) {
        if let onClick, isEnabled, event.charactersIgnoringModifiers == " " || event.charactersIgnoringModifiers == "\r" {
            onClick()
        } else {
            super.keyDown(with: event)
        }
    }

    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill() }
}

// macOS: CommunityToolkit SettingsExpander -> a header row with a native disclosure button whose nested rows open below
// it inside the same group, as System Settings' disclosure rows do. The items stay in `items` while collapsed, as
// upstream's Items do, so the settings search can find them.
@MainActor
final class SettingsExpander: NSView {
    let card: SettingsCard
    let items: [SettingsCard]
    var header: String { card.header }
    var isExpanded: Bool { didSet { update(animated: window != nil) } }
    var isItemsHeaderVisible = true { didSet { itemsHeaderHost?.isHidden = !isItemsHeaderVisible } }

    private let body = NSStackView()
    private let disclosure = NSButton()
    private var itemsHeaderHost: NSView?

    init(header: String, description: String? = nil, icon: NSView? = nil, content: NSView? = nil,
         itemsHeader: NSView? = nil, items: [SettingsCard] = [], isExpanded: Bool = false) {
        card = SettingsCard(header: header, description: description, icon: icon, content: content)
        self.items = items
        self.isExpanded = isExpanded
        super.init(frame: .zero)

        // The disclosure bezel rotates its chevron itself, and skips the animation when Reduce Motion is on.
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.onOff)
        disclosure.title = ""
        disclosure.setAccessibilityLabel(header)
        disclosure.target = self
        disclosure.action = #selector(toggle)
        card.placement = .expanderHeader
        card.onClick = { [weak self] in self?.isExpanded.toggle() }
        card.addAccessory(disclosure)
        body.orientation = .vertical
        body.spacing = 0
        if let itemsHeader {
            let host = NSView()
            host.fill(with: itemsHeader, insets: .init(top: 8, left: 10, bottom: 8, right: 10))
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
        fill(with: stack)
        update(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func toggle() { isExpanded = disclosure.state == .on }

    private func update(animated: Bool) {
        disclosure.state = isExpanded ? .on : .off
        card.setAccessibilityExpanded(isExpanded)
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let root = window?.contentView else {
            body.isHidden = !isExpanded
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.allowsImplicitAnimation = true
            body.isHidden = !isExpanded
            root.layoutSubtreeIfNeeded()
        }
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isExpanded else { return }
        SettingsGroup.drawSeparators(between: [card] + body.arrangedSubviews, in: self)
    }
}

// macOS: the stack of separate cards on upstream's pages -> System Settings' grouped form: the rows between two section
// headers share one rounded fill with hairline separators. Increase Contrast adds a separator-coloured outline.
@MainActor
final class SettingsGroup: NSView {
    private let stack = NSStackView()

    init(_ rows: [NSView]) {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.spacing = 0
        for row in rows {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        fill(with: stack)
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    static let cornerRadius: CGFloat = 10

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        NSColor.quaternarySystemFill.setFill()
        path.fill()
        Self.drawSeparators(between: stack.arrangedSubviews, in: self)
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.separatorColor.setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).stroke()
        }
    }

    // A hairline above every visible row but the first, inset 10 pt from both sides.
    static func drawSeparators(between rows: [NSView], in view: NSView) {
        let scale = view.window?.backingScaleFactor ?? 2
        NSColor.separatorColor.setFill()
        for row in rows.filter({ !$0.isHiddenOrHasHiddenAncestor }).dropFirst() {
            let y = view.convert(row.bounds, from: row).minY
            NSRect(x: 10, y: y, width: view.bounds.width - 20, height: 1 / scale).fill()
        }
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
        view.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        view.contentTintColor = .secondaryLabelColor
        return view
    }

    static func path(_ data: String) -> NSView {
        let icon = ThemedIcon()
        icon.iconType = .outline
        icon.iconSize = 16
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
        // System Settings' grouped forms use the mini switch.
        control.controlSize = .mini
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

// The StackPanel every upstream settings page uses, with System Settings' type sizes: a 15 pt semibold page title and
// 13 pt semibold section headers. The rows between two headers become one SettingsGroup.
@MainActor
enum SettingsPageLayout {
    static func title(_ text: String) -> NSView {
        Heading(text, font: .systemFont(ofSize: 15, weight: .semibold), insets: .init(top: 0, left: 0, bottom: 12, right: 0))
    }

    static func section(_ text: String) -> NSView {
        Heading(text, font: .systemFont(ofSize: 13, weight: .semibold), insets: .init(top: 20, left: 10, bottom: 8, right: 10))
    }

    static func stack(_ views: [NSView]) -> NSStackView {
        var arranged: [NSView] = []
        var rows: [NSView] = []
        func closeGroup() {
            if !rows.isEmpty { arranged.append(SettingsGroup(rows)) }
            rows = []
        }
        for view in views {
            if view is Heading {
                closeGroup()
                arranged.append(view)
            } else {
                rows.append(view)
            }
        }
        closeGroup()
        let stack = NSStackView(views: arranged)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        for view in arranged { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private final class Heading: NSView {
        init(_ text: String, font: NSFont, insets: NSEdgeInsets) {
            super.init(frame: .zero)
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = font
            label.setAccessibilityRole(.staticText)
            fill(with: label, insets: insets)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    }
}
