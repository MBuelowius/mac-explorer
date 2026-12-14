// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

// Chooses the property that items are sorted or grouped by from a grouped list.
@MainActor
final class LayoutPropertyPickerPage: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let viewModel: LayoutPropertyPickerViewModel
    private let bindings = SettingsBindings()
    private let choicesList = KeyTableView()
    private var subscription: AnyCancellable?

    init(_ viewModel: LayoutPropertyPickerViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)

        let description = NSTextField(wrappingLabelWithString: viewModel.description)
        description.textColor = App.brush("TextFillColorSecondaryBrush")

        let search = NSSearchField()
        search.placeholderString = viewModel.searchPlaceholder
        search.setAccessibilityLabel(viewModel.searchPlaceholder)
        search.delegate = self

        choicesList.addTableColumn(NSTableColumn(identifier: .init("Choice")))
        choicesList.headerView = nil
        choicesList.rowHeight = 36
        choicesList.style = .plain
        choicesList.backgroundColor = .clear
        choicesList.dataSource = self
        choicesList.delegate = self
        choicesList.target = self
        choicesList.action = #selector(choicesListItemClick)
        choicesList.onKeyDown = { [weak self] in self?.choicesListKeyDown($0) ?? false }
        let list = ColumnCustomizationPage.card(choicesList, insets: .init(top: 4, left: 0, bottom: 4, right: 0))

        let select = NSButton(title: "Select".getLocalizedResource(), target: nil, action: nil)
        select.keyEquivalent = "\r"
        bindings.onAction(select) { viewModel.select() }
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        cancel.keyEquivalent = "\u{1b}"
        bindings.onAction(cancel) { viewModel.cancel() }
        for button in [select, cancel] { button.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [spacer, select, cancel])
        actions.spacing = 8

        let stack = NSStackView(views: [description, search, list, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = .init(top: 12, left: 16, bottom: 12, right: 16)
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true }
        list.setContentHuggingPriority(.init(1), for: .vertical)
        fill(with: stack)

        subscription = viewModel.propertyChanged.sink { [weak self] _ in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, let row = viewModel.items.firstIndex(where: { $0 === viewModel.selectedItem }) { choicesList.scrollRowToVisible(row) }
    }

    private func reload() {
        choicesList.reloadData()
        if let row = viewModel.items.firstIndex(where: { $0 === viewModel.selectedItem }) {
            choicesList.selectRowIndexes([row], byExtendingSelection: false)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = viewModel.items[row]
        let content: NSView
        if item.isGroup {
            let chevron = NSImageView(image: NSImage(systemSymbolName: item.isExpanded ? "chevron.down" : "chevron.right",
                                                     accessibilityDescription: nil) ?? NSImage())
            chevron.symbolConfiguration = .init(pointSize: 10, weight: .regular)
            chevron.contentTintColor = .secondaryLabelColor
            chevron.widthAnchor.constraint(equalToConstant: 20).isActive = true
            let name = NSTextField(labelWithString: item.displayName)
            name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            let row = NSStackView(views: [chevron, name])
            row.spacing = 8
            content = row
        } else {
            // The radio button only shows the selection; the row click selects, as upstream's hit-test-invisible one.
            let radio = NSButton(radioButtonWithTitle: item.displayName, target: nil, action: nil)
            radio.state = item.isSelected ? .on : .off
            radio.lineBreakMode = .byTruncatingTail
            radio.refusesFirstResponder = true
            radio.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            bindings.onAction(radio) { [weak self] in self?.viewModel.activate(item) }
            content = radio
        }
        let cell = NSTableCellView()
        cell.setAccessibilityLabel(item.displayName)
        if item.isGroup { cell.setAccessibilityExpanded(item.isExpanded) }
        cell.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: item.isGroup || item.group == nil ? 8 : 36),
            content.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSSearchField { viewModel.searchQuery = field.stringValue }
    }

    @objc private func choicesListItemClick() {
        let row = choicesList.clickedRow
        if row >= 0 { viewModel.activate(viewModel.items[row]) }
    }

    private func choicesListKeyDown(_ event: NSEvent) -> Bool {
        let row = choicesList.selectedRow
        guard row >= 0 else { return false }
        let item = viewModel.items[row]
        switch Int(event.keyCode) {
        case 124 where item.isGroup && !item.isExpanded, 123 where item.isGroup && item.isExpanded:
            viewModel.toggleExpanded(item)
        case 123 where item.isChoice && item.group != nil:
            if let index = viewModel.items.firstIndex(where: { $0 === item.group }) {
                choicesList.selectRowIndexes([index], byExtendingSelection: false)
            }
        case 49:
            viewModel.activate(item)
        default:
            return false
        }
        return true
    }
}
