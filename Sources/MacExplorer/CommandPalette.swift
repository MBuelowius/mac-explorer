import AppKit

@MainActor
final class CommandPalette: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private struct Command {
        let title: String
        let shortcut: String
        let item: NSMenuItem
        let target: AnyObject
    }
    private let search = NSSearchField()
    private let table = NSTableView()
    private let count = NSTextField(labelWithString: "")
    private var commands: [Command] = []
    private var matches: [Command] = []
    private weak var host: NSWindow?
    private let go: (String) -> Void

    init(host: NSWindow, go: @escaping (String) -> Void) {
        self.host = host
        self.go = go
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 450), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "Command Palette"
        panel.isReleasedWhenClosed = false
        let content = panel.contentView!
        search.placeholderString = "Search commands or enter a folder path"
        search.setAccessibilityLabel("Search commands")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        let name = NSTableColumn(identifier: .init("name")); name.width = 430
        let key = NSTableColumn(identifier: .init("key")); key.width = 130
        table.addTableColumn(name); table.addTableColumn(key)
        table.headerView = nil
        table.rowHeight = 30
        table.dataSource = self; table.delegate = self
        table.target = self; table.doubleAction = #selector(runSelected)
        table.setAccessibilityLabel("Available commands")
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true
        let run = NSButton(title: "Run", target: self, action: #selector(runSelected))
        run.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let footer = NSStackView(views: [count, NSView(), cancel, run]); footer.spacing = 10
        count.font = .systemFont(ofSize: 11); count.textColor = .secondaryLabelColor
        for view in [search, scroll, footer] { view.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(view) }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 16), search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16), search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16), scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            footer.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12), footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16), footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16), footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
        collect(NSApp.mainMenu!, prefix: "")
        filter()
        host.beginSheet(panel)
        panel.makeFirstResponder(search)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic palette") }

    private func collect(_ menu: NSMenu, prefix: String) {
        for item in menu.items where !item.isSeparatorItem {
            let title = prefix.isEmpty ? item.title : prefix + " › " + item.title
            if let submenu = item.submenu { collect(submenu, prefix: title); continue }
            guard let action = item.action, action != #selector(ExplorerWindow.showCommandPalette(_:)),
                  let target = NSApp.target(forAction: action, to: item.target, from: item) as AnyObject? else { continue }
            if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) { continue }
            if let validator = target as? NSUserInterfaceValidations, !validator.validateUserInterfaceItem(item) { continue }
            guard item.isEnabled else { continue }
            let modifiers = item.keyEquivalentModifierMask
            let shortcut = item.keyEquivalent.isEmpty ? "" : (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "") + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
            commands.append(Command(title: title, shortcut: shortcut, item: item, target: target))
        }
    }

    private func filter() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = commands.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        table.reloadData()
        if !matches.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        count.stringValue = query.hasPrefix("/") || query.hasPrefix("~") ? "Return opens this folder" : "\(matches.count) available commands"
    }
    func controlTextDidChange(_ obj: Notification) { filter() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)) || commandSelector == #selector(NSResponder.moveUp(_:)) {
            let delta = commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let row = max(0, min(matches.count - 1, table.selectedRow + delta))
            if matches.indices.contains(row) { table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false); table.scrollRowToVisible(row) }
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { runSelected(); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { cancel(); return true }
        return false
    }
    @objc private func runSelected() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.hasPrefix("/") || query.hasPrefix("~") { dismiss(); go(query); return }
        guard matches.indices.contains(table.selectedRow) else { return }
        let command = matches[table.selectedRow]
        dismiss()
        NSApp.sendAction(command.item.action!, to: command.target, from: command.item)
    }
    @objc private func cancel() { dismiss() }
    private func dismiss() { if let window { host?.endSheet(window); window.orderOut(nil) }; host?.makeKeyAndOrderFront(nil) }
    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let field = NSTextField(labelWithString: tableColumn?.identifier.rawValue == "key" ? matches[row].shortcut : matches[row].title)
        field.lineBreakMode = .byTruncatingMiddle
        if tableColumn?.identifier.rawValue == "key" { field.textColor = .secondaryLabelColor; field.alignment = .right }
        return field
    }
}
