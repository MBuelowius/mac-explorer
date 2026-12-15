// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class AddItemDialog: NSObject, IDialog, NSTableViewDataSource, NSTableViewDelegate {
    let viewModel: AddItemDialogViewModel
    private let addItemService = Ioc.default.getRequiredService(IAddItemService.self)
    private let alert = NSAlert()
    private let tableView = ChoosingTableView()

    init(_ viewModel: AddItemDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "AddDialog/Title".getLocalizedResource()
        viewModel.addItemsToList(addItemService.getEntries())

        tableView.addTableColumn(NSTableColumn(identifier: .init("Item")))
        tableView.headerView = nil
        tableView.rowHeight = 40
        tableView.style = .inset
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(choose)
        tableView.onChoose = { [unowned self] in choose() }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: min(CGFloat(viewModel.addItemsList.count) * 44 + 12, 320)))
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        // macOS: the templates folder replaces the ShellNew registry, so the dialog links to it.
        let templatesButton = NSButton(title: "MacOS.AddItemDialogOpenTemplatesFolder".getLocalizedResource(),
                                       target: self, action: #selector(openTemplatesFolder))
        templatesButton.bezelStyle = .inline
        let stack = NSStackView(views: [scroll, templatesButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = NSSize(width: 380, height: scroll.frame.height + 28)
        alert.accessoryView = stack
        alert.addButton(withTitle: "Cancel".getLocalizedResource()).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = tableView
        tableView.selectRowIndexes([0], byExtendingSelection: false)

        _ = await DialogDisplayHelper.showAsync(alert)
        return viewModel.resultType.itemType == .cancel ? .none : .primary
    }

    func hide() { DialogDisplayHelper.hide(alert) }

    @objc private func choose() {
        guard viewModel.addItemsList.indices.contains(tableView.selectedRow),
              let itemResult = viewModel.addItemsList[tableView.selectedRow].itemResult else { return }
        viewModel.resultType = itemResult
        hide()
    }

    @objc private func openTemplatesFolder() {
        Task {
            await addItemService.initializeAsync()
            NSWorkspace.shared.open(AddItemService.templatesDirectory)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.addItemsList.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = viewModel.addItemsList[row]
        let image = NSImageView(image: item.icon ?? NSImage(systemSymbolName: item.glyph ?? "doc", accessibilityDescription: item.header) ?? NSImage())
        image.symbolConfiguration = .init(pointSize: 18, weight: .regular)
        image.widthAnchor.constraint(equalToConstant: 28).isActive = true
        image.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let header = NSTextField(labelWithString: item.header ?? "")
        let subHeader = NSTextField(labelWithString: item.subHeader ?? "")
        subHeader.textColor = .secondaryLabelColor
        subHeader.font = .preferredFont(forTextStyle: .caption1)
        let text = NSStackView(views: [header, subHeader])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        let row = NSStackView(views: [image, text])
        row.spacing = 10
        return row
    }
}

// Return chooses the selected row, as a click does.
private final class ChoosingTableView: NSTableView {
    var onChoose: () -> Void = {}

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onChoose() } else { super.keyDown(with: event) }
    }
}
