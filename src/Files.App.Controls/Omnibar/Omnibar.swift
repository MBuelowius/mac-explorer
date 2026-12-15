// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class Omnibar: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    public var modes: [OmnibarMode] = [] { didSet { populateModes(replacing: oldValue) } }
    public var currentSelectedMode: OmnibarMode? { didSet { changeMode(from: oldValue) } }
    public var currentSelectedModeName: String? {
        get { currentSelectedMode?.modeName }
        set {
            if let mode = modes.first(where: { $0.modeName == newValue }) { currentSelectedMode = mode }
        }
    }
    public var autoSuggestBoxPadding = NSEdgeInsets() { didSet { needsLayout = true } }
    public private(set) var isFocused = false
    public var clearButtonToolTip: String { didSet { clearButton.label = clearButtonToolTip } }
    public var backgroundBrush: NSColor? { didSet { needsDisplay = true; needsLayout = true } }
    public var borderBrush: NSColor? { didSet { needsDisplay = true } }

    public var querySubmitted: ((OmnibarQuerySubmittedEventArgs) -> Void)?
    public var suggestionChosen: ((OmnibarSuggestionChosenEventArgs) -> Void)?
    public var textChanged: ((OmnibarTextChangedEventArgs) -> Void)?
    public var modeChanged: ((OmnibarModeChangedEventArgs) -> Void)?
    public var isFocusedChanged: ((OmnibarIsFocusedChangedEventArgs) -> Void)?
    public var focusRedirectRequested: (() -> Void)?

    private let textBox = OmnibarTextField()
    private let glass = NSGlassEffectView()
    private let clearButton: ToolbarButton
    private let suggestionTable = OmnibarSuggestionsListView()
    private let suggestionScroll = NSScrollView()
    private let suggestionMaterial = NSVisualEffectView()
    private let suggestionPanel = NSPanel(
        contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
    )
    private var separators: [OmnibarModeSeparator] = []
    private var inactiveContent: NSView?
    private weak var previousFocus: NSResponder?
    private var userInput = ""
    private var applyingText = false
    private var suggestionSelectedByUser = false
    private var suggestionsOpen = false
    private let accessibilityLabel: String

    public init(
        accessibilityLabel: String = String(localized: "Address bar"),
        clearButtonToolTip: String = String(localized: "Clear"),
        suggestionsAccessibilityLabel: String = String(localized: "Suggestions")
    ) {
        self.accessibilityLabel = accessibilityLabel
        self.clearButtonToolTip = clearButtonToolTip
        clearButton = ToolbarButton(label: clearButtonToolTip)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilityLabel)
        // macOS: WinUI's translucent fill and 1 px stroke -> a Liquid Glass capsule, as the macOS 26 toolbar search
        // field draws. A caller's backgroundBrush still replaces it.
        addSubview(glass)

        textBox.delegate = self
        textBox.onFocus = { [weak self] previous in
            guard let self, !self.isFocused else { return }
            self.previousFocus = previous
            self.setFocused(true)
        }
        textBox.isBordered = false
        textBox.drawsBackground = false
        // macOS: 13 pt, the AppKit control text size, instead of WinUI's 14.
        textBox.font = .systemFont(ofSize: NSFont.systemFontSize)
        textBox.cell?.usesSingleLineMode = true
        textBox.setAccessibilityLabel(accessibilityLabel)
        textBox.setAccessibilityRole(.textField)
        // macOS: WinUI's focused text-box border and selection brush -> AppKit focus ring and field-editor selection;
        // OmnibarTextField shapes the ring like the capsule, as NSSearchField does, rather than around its own frame.
        textBox.focusRingType = .default
        addSubview(textBox)

        clearButton.symbolName = "xmark"
        clearButton.symbolPointSize = 10
        clearButton.showsLabel = false
        clearButton.click = { [weak self] in
            guard let self else { return }
            self.updateText("", reason: .userInput)
            self.focusTextBox(selectAll: false)
        }
        addSubview(clearButton)

        // macOS: WinUI suggestions Popup and ListView -> a nonactivating child panel with a native table and scroll dynamics.
        suggestionPanel.becomesKeyOnlyIfNeeded = true
        suggestionPanel.hasShadow = true
        suggestionPanel.isOpaque = false
        suggestionPanel.backgroundColor = .clear
        suggestionPanel.isReleasedWhenClosed = false
        suggestionPanel.hidesOnDeactivate = true
        // macOS: the suggestion Popup's flat FAFAFA/2C2C2C fill -> the menu material, as AppKit pop-up lists draw. Always active:
        // the panel never becomes key, and it only shows while the app is.
        suggestionMaterial.material = .menu
        suggestionMaterial.state = .active
        suggestionMaterial.wantsLayer = true
        suggestionMaterial.layer?.cornerRadius = 8
        suggestionMaterial.layer?.masksToBounds = true
        suggestionScroll.drawsBackground = false
        suggestionScroll.frame = suggestionMaterial.bounds
        suggestionScroll.autoresizingMask = [.width, .height]
        suggestionMaterial.addSubview(suggestionScroll)
        suggestionScroll.hasVerticalScroller = true
        suggestionScroll.autohidesScrollers = true
        suggestionScroll.borderType = .noBorder
        suggestionScroll.setAccessibilityLabel(suggestionsAccessibilityLabel)
        suggestionTable.setAccessibilityLabel(suggestionsAccessibilityLabel)
        suggestionTable.headerView = nil
        suggestionTable.backgroundColor = .clear
        suggestionTable.intercellSpacing = .zero
        suggestionTable.rowHeight = 32
        suggestionTable.style = .plain
        suggestionTable.allowsEmptySelection = true
        suggestionTable.autoresizingMask = [.width]
        suggestionTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = NSTableColumn(identifier: .init("Suggestions"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        suggestionTable.addTableColumn(column)
        suggestionTable.delegate = self
        suggestionTable.dataSource = self
        suggestionTable.target = self
        suggestionTable.action = #selector(submitClickedSuggestion(_:))
        suggestionScroll.documentView = suggestionTable
        suggestionPanel.contentView = suggestionMaterial
        modePresentationChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // 38 pt matches both WinUI's omnibar and the macOS 26 toolbar search field, measured in Finder.
    public override var intrinsicContentSize: NSSize { .init(width: NSView.noIntrinsicMetric, height: 38) }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { setSuggestionsOpen(false) }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if let backgroundBrush {
            backgroundBrush.setFill()
            path.fill()
        }
        if let borderBrush {
            borderBrush.setStroke()
            path.stroke()
        }
    }

    public override func mouseDown(with event: NSEvent) {
        if currentSelectedMode != nil { focusTextBox() } else { super.mouseDown(with: event) }
    }

    public override func layout() {
        super.layout()
        glass.frame = bounds
        glass.cornerRadius = bounds.height / 2
        glass.isHidden = backgroundBrush != nil
        let modeWidth: CGFloat = 48
        let separatorWidth: CGFloat = 9
        let normalWidth = modeWidth * CGFloat(modes.count) + separatorWidth * CGFloat(separators.count)
        let extraWidth = max(0, bounds.width - 4 - normalWidth)
        let innerHeight = max(0, bounds.height - 4)
        let y: CGFloat = 2
        var x: CGFloat = 2
        for (index, mode) in modes.enumerated() {
            if index > 0 {
                separators[index - 1].frame = NSRect(x: x, y: y, width: separatorWidth, height: innerHeight)
                x += separatorWidth
            }
            let active = mode === currentSelectedMode
            let width = modeWidth + (active ? extraWidth : 0)
            mode.modeButton.frame = NSRect(x: x + 1, y: y, width: 46, height: innerHeight)
            mode.modeButton.cornerRadius = innerHeight / 2
            if active {
                inactiveContent?.frame = NSRect(x: x, y: y, width: width, height: innerHeight)
                let left = x + modeWidth + autoSuggestBoxPadding.left
                let right = x + width - 8 - autoSuggestBoxPadding.right
                let clearWidth: CGFloat = clearButton.isHidden ? 0 : 26
                let textHeight: CGFloat = 20
                textBox.frame = NSRect(
                    x: left, y: (bounds.height - textHeight) / 2,
                    width: max(0, right - left - clearWidth), height: textHeight
                )
                clearButton.frame = NSRect(x: max(left, right - clearWidth), y: y + 3, width: clearWidth, height: max(0, innerHeight - 6))
            }
            x += width
        }
        if suggestionsOpen { positionSuggestions() }
        textBox.noteFocusRingMaskChanged()
    }

    private func populateModes(replacing oldModes: [OmnibarMode]) {
        for mode in oldModes {
            mode.modeButton.removeFromSuperview()
            mode.owner = nil
        }
        separators.forEach { $0.removeFromSuperview() }
        separators = modes.dropFirst().map { _ in
            let view = OmnibarModeSeparator()
            addSubview(view)
            return view
        }
        for mode in modes {
            mode.owner = self
            addSubview(mode.modeButton, positioned: .below, relativeTo: clearButton)
        }
        if !modes.contains(where: { $0 === currentSelectedMode }) {
            currentSelectedMode = modes.first(where: \.isDefault) ?? modes.first
        } else {
            modePresentationChanged()
        }
    }

    func activate(_ mode: OmnibarMode) {
        currentSelectedMode = mode
        focusTextBox()
    }

    private func changeMode(from previous: OmnibarMode?) {
        guard previous !== currentSelectedMode else { return }
        userInput = currentSelectedMode?.text ?? ""
        assignText(userInput, selectAll: isFocused)
        suggestionSelectedByUser = false
        modePresentationChanged()
        reloadSuggestions()
        if let mode = currentSelectedMode {
            modeChanged?(.init(oldMode: previous, newMode: mode))
            if mode.isAutoFocusEnabled { focusTextBox() }
        }
    }

    func modePresentationChanged() {
        let current = currentSelectedMode
        let content = isFocused ? nil : current?.contentOnInactive
        if inactiveContent !== content {
            inactiveContent?.removeFromSuperview()
            inactiveContent = content
            if let content {
                if let breadcrumb = content as? BreadcrumbBar {
                    breadcrumb.emptySpaceClicked = { [weak self] in self?.focusTextBox() }
                }
                addSubview(content, positioned: .below, relativeTo: clearButton)
            }
        }
        for mode in modes {
            let active = mode === current
            mode.modeButton.label = mode.modeName
            mode.modeButton.themedIcon = active && isFocused ? mode.iconOnActive : mode.iconOnInactive
            mode.modeButton.iconView.isFilled = active && isFocused
            mode.modeButton.isAccented = active && isFocused
            mode.modeButton.iconView.iconType = .outline
            mode.modeButton.isHidden = active && content != nil
        }
        textBox.isHidden = current == nil || content != nil
        textBox.placeholderString = current?.placeholderText
        textBox.setAccessibilityLabel(current?.modeName ?? accessibilityLabel)
        clearButton.isHidden = !isFocused || textBox.stringValue.isEmpty
        needsLayout = true
    }

    func modeTextChanged(_ mode: OmnibarMode) {
        guard mode === currentSelectedMode, !applyingText else { return }
        userInput = mode.text
        assignText(mode.text, selectAll: isFocused)
        clearButton.isHidden = !isFocused || mode.text.isEmpty
        needsLayout = true
        textChanged?(.init(mode: mode, reason: .programmaticChange))
    }

    func modeSuggestionsChanged(_ mode: OmnibarMode) {
        if mode === currentSelectedMode { reloadSuggestions() }
    }

    public func focusWithCaretAtEnd() {
        focusTextBox(selectAll: false)
    }

    public func focusTextBox() {
        focusTextBox(selectAll: true)
    }

    private func focusTextBox(selectAll: Bool) {
        guard currentSelectedMode != nil, let window else { return }
        if !isFocused {
            previousFocus = (window.firstResponder as? NSTextView)?.delegate as? NSResponder ?? window.firstResponder
            textBox.isHidden = false
        }
        if window.makeFirstResponder(textBox) {
            setFocused(true)
            selectText(selectAll: selectAll)
        } else {
            modePresentationChanged()
        }
    }

    private func selectText(selectAll: Bool) {
        let length = (textBox.stringValue as NSString).length
        textBox.currentEditor()?.selectedRange = selectAll ? NSRange(location: 0, length: length) : NSRange(location: length, length: 0)
    }

    private func assignText(_ text: String, selectAll: Bool = false) {
        textBox.stringValue = text
        textBox.currentEditor()?.string = text
        selectText(selectAll: selectAll)
    }

    private func setFocused(_ focused: Bool) {
        guard isFocused != focused else { return }
        isFocused = focused
        suggestionSelectedByUser = false
        if focused { userInput = textBox.stringValue }
        modePresentationChanged()
        if focused { reloadSuggestions() } else { setSuggestionsOpen(false) }
        isFocusedChanged?(.init(isFocused: focused))
    }

    private func updateText(_ text: String, reason: OmnibarTextChangeReason, fromEditor: Bool = false) {
        guard let mode = currentSelectedMode else { return }
        if !fromEditor { assignText(text) }
        applyingText = true
        mode.text = text
        applyingText = false
        if reason == .userInput {
            userInput = text
            suggestionSelectedByUser = false
        }
        clearButton.isHidden = !isFocused || text.isEmpty
        needsLayout = true
        textChanged?(.init(mode: mode, reason: reason))
        if reason == .userInput { reloadSuggestions() }
    }

    public func controlTextDidBeginEditing(_ notification: Notification) {
        setFocused(true)
    }

    public func controlTextDidEndEditing(_ notification: Notification) {
        setFocused(false)
    }

    public func controlTextDidChange(_ notification: Notification) {
        updateText(textBox.stringValue, reason: .userInput, fromEditor: true)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let row = suggestionTable.selectedRow
            submit(suggestionsOpen ? suggestion(at: row) : nil)
            return true
        case #selector(NSResponder.moveUp(_:)) where suggestionsOpen:
            moveSuggestion(by: -1)
            return true
        case #selector(NSResponder.moveDown(_:)) where suggestionsOpen:
            moveSuggestion(by: 1)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if suggestionsOpen {
                suggestionTable.deselectAll(nil)
                updateText(userInput, reason: .programmaticChange)
                setSuggestionsOpen(false)
            } else {
                if let previousFocus { window?.makeFirstResponder(previousFocus) }
                if previousFocus == nil || isFocused {
                    window?.makeFirstResponder(nil)
                    focusRedirectRequested?()
                }
                setFocused(false)
            }
            return true
        default:
            return false
        }
    }

    public func chooseSuggestionItem(_ item: Any, isOriginatedFromArrowKey: Bool = false) {
        guard let mode = currentSelectedMode else { return }
        if mode.updateTextOnSelect || (isOriginatedFromArrowKey && mode.updateTextOnArrowKeys) {
            updateText(mode.displayText(for: item), reason: .suggestionChosen)
        }
        suggestionChosen?(.init(mode: mode, selectedItem: item))
    }

    private func moveSuggestion(by step: Int) {
        let current = suggestionTable.selectedRow
        let next = step > 0 && !suggestionSelectedByUser && current >= 0 ? current : current + step
        suggestionSelectedByUser = true
        if let item = suggestion(at: next) {
            suggestionTable.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            suggestionTable.scrollRowToVisible(next)
            chooseSuggestionItem(item, isOriginatedFromArrowKey: true)
        } else {
            suggestionTable.deselectAll(nil)
            updateText(userInput, reason: .programmaticChange)
        }
    }

    private func submit(_ item: Any?) {
        guard let mode = currentSelectedMode else { return }
        querySubmitted?(.init(mode: mode, item: item, text: textBox.stringValue))
        setSuggestionsOpen(false)
    }

    private func suggestion(at row: Int) -> Any? {
        guard let items = currentSelectedMode?.itemsSource, items.indices.contains(row) else { return nil }
        return items[row]
    }

    @objc private func submitClickedSuggestion(_ sender: NSTableView) {
        guard let item = suggestion(at: sender.clickedRow) else { return }
        chooseSuggestionItem(item)
        submit(item)
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { currentSelectedMode?.itemsSource.count ?? 0 }

    public func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let mode = currentSelectedMode, let item = suggestion(at: row) else { return nil }
        if let view = mode.itemTemplate?(item) { return view }
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: mode.displayText(for: item))
        label.font = .systemFont(ofSize: 14)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        cell.setAccessibilityLabel(label.stringValue)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func reloadSuggestions() {
        let previous = suggestionTable.selectedRow
        suggestionTable.reloadData()
        let count = suggestionTable.numberOfRows
        if count > 0, currentSelectedMode?.isFirstSuggestionAutoSelected == true, !suggestionSelectedByUser {
            suggestionTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            suggestionTable.scrollRowToVisible(0)
        } else if suggestionSelectedByUser, previous >= 0, previous < count {
            suggestionTable.selectRowIndexes(IndexSet(integer: previous), byExtendingSelection: false)
        } else {
            suggestionTable.deselectAll(nil)
        }
        setSuggestionsOpen(isFocused && count > 0)
    }

    private func setSuggestionsOpen(_ open: Bool) {
        guard open, let window else {
            suggestionsOpen = false
            suggestionPanel.orderOut(nil)
            suggestionPanel.parent?.removeChildWindow(suggestionPanel)
            return
        }
        suggestionsOpen = true
        positionSuggestions()
        if suggestionPanel.parent !== window {
            suggestionPanel.parent?.removeChildWindow(suggestionPanel)
            window.addChildWindow(suggestionPanel, ordered: .above)
        }
        if !suggestionPanel.isVisible { suggestionPanel.orderFront(nil) }
    }

    private func positionSuggestions() {
        guard let window else { return }
        let target = window.convertToScreen(convert(bounds, to: nil))
        let visible = window.screen?.visibleFrame ?? target
        let desiredHeight = min(CGFloat(suggestionTable.numberOfRows) * suggestionTable.rowHeight + 8, 320)
        let below = max(0, target.minY - visible.minY - 1)
        let above = max(0, visible.maxY - target.maxY - 1)
        let opensBelow = below >= desiredHeight || below >= above
        let height = min(desiredHeight, opensBelow ? below : above)
        let width = min(target.width, visible.width)
        let x = min(max(target.minX, visible.minX), visible.maxX - width)
        let y = opensBelow ? target.minY - height - 1 : target.maxY + 1
        suggestionPanel.appearance = effectiveAppearance
        suggestionPanel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
}

private final class OmnibarTextField: NSTextField {
    var onFocus: ((NSResponder?) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let responder = window?.firstResponder
        let previous = (responder as? NSTextView)?.delegate as? NSResponder ?? responder
        let focused = super.becomeFirstResponder()
        if focused { onFocus?(previous === self ? nil : previous) }
        return focused
    }

    // macOS: the ring belongs to the whole capsule the Omnibar draws, not to the text area inset inside it.
    override var focusRingMaskBounds: NSRect {
        guard let superview else { return bounds }
        return convert(superview.bounds, from: superview)
    }

    override func drawFocusRingMask() {
        let capsule = focusRingMaskBounds
        let radius = capsule.height / 2
        NSBezierPath(roundedRect: capsule, xRadius: radius, yRadius: radius).fill()
    }
}

private final class OmnibarSuggestionsListView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
