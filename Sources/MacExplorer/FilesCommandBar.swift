import AppKit

/// AppKit port of Files.App/UserControls/Toolbar.xaml and Toolbar.xaml.cs.
/// The vendored XAML remains the source reference; command execution belongs to ExplorerWindow.
@MainActor
final class FilesCommandBar: NSView, NSMenuDelegate {
    var chooseLayout: ((NSView) -> Void)?

    enum CommandID: String, CaseIterable {
        case new, cut, copy, paste, rename, share, trash
        case selection, sort, filter, layout, preview
        case dualPane = "dual-pane"
        case more

        var title: String {
            switch self {
            case .dualPane: "Dual Pane"
            default: rawValue.capitalized
            }
        }

        var context: Bool {
            switch self {
            case .new, .cut, .copy, .paste, .rename, .share, .trash: true
            default: false
            }
        }
    }

    private struct Command {
        let id: CommandID
        let button: NSButton
        let menu: NSMenu?
        let width: CGFloat
        var visible = true

        var title: String { id.title }
        var context: Bool { id.context }
    }

    private static let orderKey = "fileCommandOrder"
    private static let hiddenKey = "hiddenFileCommandIDs"
    private static let legacyHiddenKey = "hiddenFileCommands"
    private let defaults: UserDefaults
    private var commands: [Command] = []
    private var hiddenCommands = Set<CommandID>()
    private var lastState = (location: false, selection: 0, paste: false, busy: false)
    private let contextBackdrop = ChromeGlassBackdrop(cornerRadius: 12)
    private let baseBackdrop = ChromeGlassBackdrop(cornerRadius: 12)
    let overflowMenu = NSMenu(title: "More Commands")
    private let overflowButton = NSButton()
    private weak var actionTarget: AnyObject?
    private var overflowIndices: [Int] = []
    private let buttonWidth: CGFloat = 32
    private let gap: CGFloat = 4

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 40) }

    init(target: AnyObject, newMenu: NSMenu, sortMenu: NSMenu, filterMenu: NSMenu,
         viewMenu: NSMenu, moreMenu: NSMenu, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        actionTarget = target
        super.init(frame: .zero)
        addSubview(contextBackdrop)
        addSubview(baseBackdrop)
        // Toolbar.xaml: ContextCommandBar; Toolbar.xaml.cs: PopulateToolbarItems,
        // GetActiveToolbarContexts and CreateToolbarElement bind visibility and executability.
        add(.new, symbol: "plus", menu: newMenu)
        add(.cut, symbol: "scissors", action: "cut:")
        add(.copy, symbol: "doc.on.doc", action: "copy:")
        add(.paste, symbol: "doc.on.clipboard", action: "paste:")
        add(.rename, symbol: "pencil", action: "renameItem:")
        add(.share, symbol: "square.and.arrow.up", action: "shareItems:")
        add(.trash, symbol: "trash", action: "trashItems:")
        // Toolbar.xaml: BaseCommandBar / ArrangementOptions, FilterHeader,
        // LayoutOptionsButton and PreviewPane. Dual Pane and More use host menus/actions.
        let selectionMenu = NSMenu(title: "Selection")
        for (title, action) in [("Select All", "selectAllItems:"), ("Invert Selection", "invertSelection:"), ("Clear Selection", "clearSelection:")] {
            selectionMenu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: "").target = target
        }
        add(.selection, symbol: "checklist", menu: selectionMenu)
        add(.sort, symbol: "arrow.up.arrow.down", menu: sortMenu)
        add(.filter, symbol: "line.3.horizontal.decrease", menu: filterMenu)
        add(.layout, symbol: "square.grid.2x2", menu: viewMenu)
        add(.preview, symbol: "sidebar.right", action: "togglePreviewPane:")
        add(.dualPane, symbol: "rectangle.split.2x1", action: "toggleDualPane:")
        add(.more, symbol: "ellipsis", menu: moreMenu)
        loadCustomization()

        configure(overflowButton, title: "More Commands", symbol: "chevron.down")
        overflowButton.identifier = NSUserInterfaceItemIdentifier("command-overflow")
        overflowButton.target = self
        overflowButton.action = #selector(showOverflow(_:))
        baseBackdrop.contentView.addSubview(overflowButton)
        // These are state snapshots, not responder-chain commands. AppKit must not
        // re-enable a disabled Cut/Paste/Rename when opening dynamic overflow.
        overflowMenu.autoenablesItems = false
        overflowMenu.delegate = self
        let contextMenu = NSMenu(title: "Command Bar")
        contextMenu.addItem(withTitle: "Customize Toolbar…", action: #selector(customize(_:)), keyEquivalent: "").target = self
        menu = contextMenu
        update(hasLocation: false, selectionCount: 0, canPaste: false, isOperating: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure(_ button: NSButton, title: String, symbol: String) {
        button.title = title == "New" ? "New" : ""
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = title == "New" ? .imageLeading : .imageOnly
        button.imageHugsTitle = true
        button.bezelStyle = .accessoryBarAction
        button.isBordered = true
        button.showsBorderOnlyWhileMouseInside = true
        button.borderShape = .roundedRectangle
        button.controlSize = .regular
        button.focusRingType = .exterior
        button.contentTintColor = .labelColor
        button.font = .systemFont(ofSize: 13, weight: .medium)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        button.setButtonType(.momentaryPushIn)
        button.toolTip = title
        button.setAccessibilityLabel(title)
    }

    private func add(_ id: CommandID, symbol: String, action: String? = nil, menu: NSMenu? = nil) {
        let button = NSButton()
        configure(button, title: id.title, symbol: symbol)
        button.identifier = NSUserInterfaceItemIdentifier(id.rawValue)
        if menu != nil {
            button.target = self
            button.action = #selector(showMenu(_:))
        } else {
            button.target = actionTarget
            button.action = action.map(NSSelectorFromString)
        }
        commands.append(Command(id: id, button: button, menu: menu, width: id == .new ? 72 : buttonWidth))
        (id.context ? contextBackdrop : baseBackdrop).contentView.addSubview(button)
    }

    func update(hasLocation: Bool, selectionCount: Int, canPaste: Bool, isOperating: Bool) {
        synchronizeCustomization()
        lastState = (hasLocation, selectionCount, canPaste, isOperating)
        for index in commands.indices {
            let id = commands[index].id
            let selected = selectionCount > 0
            switch id {
            case .cut, .copy, .share, .trash: commands[index].visible = hasLocation && selected
            case .rename: commands[index].visible = hasLocation && selectionCount == 1
            default: commands[index].visible = !commands[index].context || hasLocation
            }
            if hiddenCommands.contains(id) { commands[index].visible = false }
            switch id {
            case .new: commands[index].button.isEnabled = hasLocation && !isOperating
            case .paste: commands[index].button.isEnabled = hasLocation && canPaste && !isOperating
            case .cut, .trash: commands[index].button.isEnabled = hasLocation && selected && !isOperating
            case .rename: commands[index].button.isEnabled = hasLocation && selectionCount == 1 && !isOperating
            case .copy, .share: commands[index].button.isEnabled = hasLocation && selected
            case .selection, .sort, .filter, .layout: commands[index].button.isEnabled = hasLocation
            default: commands[index].button.isEnabled = true
            }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func showCustomizationMenu(relativeTo anchor: NSView) {
        makeCustomizationMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY), in: anchor)
    }

    func makeCustomizationMenu() -> NSMenu {
        if synchronizeCustomization() {
            update(hasLocation: lastState.location, selectionCount: lastState.selection, canPaste: lastState.paste, isOperating: lastState.busy)
        }
        let menu = NSMenu(title: "Visible Commands")
        menu.autoenablesItems = false
        var previousContext: Bool?
        for command in commands where command.id != .more {
            if let previousContext, previousContext != command.context { menu.addItem(.separator()) }
            previousContext = command.context
            let item = menu.addItem(withTitle: command.title, action: #selector(toggleCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.id.rawValue
            item.state = hiddenCommands.contains(command.id) ? .off : .on
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Restore Default Commands", action: #selector(resetCommands(_:)), keyEquivalent: "").target = self
        return menu
    }
    @objc private func customize(_ sender: Any?) { showCustomizationMenu(relativeTo: self) }
    @objc private func toggleCommand(_ sender: NSMenuItem) {
        synchronizeCustomization()
        guard let raw = sender.representedObject as? String, let id = CommandID(rawValue: raw), id != .more else { return }
        if hiddenCommands.contains(id) { hiddenCommands.remove(id) } else { hiddenCommands.insert(id) }
        customizationChanged()
    }
    @objc private func resetCommands(_ sender: Any?) {
        hiddenCommands = []
        applyOrder(CommandID.allCases)
        customizationChanged()
    }

    private func loadCustomization() {
        let order = (defaults.array(forKey: Self.orderKey) ?? []).compactMap { value in
            (value as? String).flatMap(CommandID.init(rawValue:))
        }
        applyOrder(order)
        if let hidden = defaults.array(forKey: Self.hiddenKey) {
            hiddenCommands = Set(hidden.compactMap { value in
                (value as? String).flatMap(CommandID.init(rawValue:))
            })
        } else {
            let titles = Set((defaults.array(forKey: Self.legacyHiddenKey) ?? []).compactMap { $0 as? String })
            hiddenCommands = Set(CommandID.allCases.filter { titles.contains($0.title) })
        }
        hiddenCommands.remove(.more)
        saveCustomization()
    }

    @discardableResult
    private func synchronizeCustomization() -> Bool {
        let order = defaults.stringArray(forKey: Self.orderKey)
        let hidden = defaults.stringArray(forKey: Self.hiddenKey)
        guard order != commands.map({ $0.id.rawValue }) || hidden.map(Set.init) != Set(hiddenCommands.map(\.rawValue)) else { return false }
        loadCustomization()
        return true
    }

    private func applyOrder(_ order: [CommandID]) {
        var seen = Set<CommandID>()
        let complete = (order + CommandID.allCases).filter { seen.insert($0).inserted }
        // Keep the port's two native groups; these are not the Windows context taxonomy.
        let grouped = complete.filter(\.context) + complete.filter { !$0.context }
        commands = grouped.compactMap { id in commands.first { $0.id == id } }
        for index in commands.indices {
            commands[index].button.tag = index
            commands[index].button.menu = makeCommandContextMenu(at: index)
        }
    }

    private func saveCustomization() {
        defaults.set(commands.map { $0.id.rawValue }, forKey: Self.orderKey)
        defaults.set(hiddenCommands.map(\.rawValue).sorted(), forKey: Self.hiddenKey)
        defaults.removeObject(forKey: Self.legacyHiddenKey)
    }

    private func customizationChanged() {
        saveCustomization()
        update(hasLocation: lastState.location, selectionCount: lastState.selection, canPaste: lastState.paste, isOperating: lastState.busy)
        window?.recalculateKeyViewLoop()
    }

    private func makeCommandContextMenu(at index: Int) -> NSMenu {
        let command = commands[index]
        let menu = NSMenu(title: command.title)
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Customize Toolbar…", action: #selector(customize(_:)), keyEquivalent: "").target = self
        let remove = menu.addItem(withTitle: "Remove", action: #selector(removeCommand(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = command.id.rawValue
        remove.isEnabled = command.id != .more
        menu.addItem(.separator())
        for (title, offset) in [("Move Earlier", -1), ("Move Later", 1)] {
            let item = menu.addItem(withTitle: title, action: #selector(moveCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.id.rawValue
            item.tag = offset
            let neighbor = index + offset
            item.isEnabled = commands.indices.contains(neighbor) && commands[neighbor].context == command.context
        }
        return menu
    }

    @objc private func removeCommand(_ sender: NSMenuItem) {
        synchronizeCustomization()
        guard let raw = sender.representedObject as? String, let id = CommandID(rawValue: raw), id != .more else { return }
        hiddenCommands.insert(id)
        customizationChanged()
    }

    @objc private func moveCommand(_ sender: NSMenuItem) {
        synchronizeCustomization()
        guard let raw = sender.representedObject as? String,
              let index = commands.firstIndex(where: { $0.id.rawValue == raw }),
              sender.tag == -1 || sender.tag == 1 else { return }
        let neighbor = index + sender.tag
        guard commands.indices.contains(neighbor), commands[index].context == commands[neighbor].context else { return }
        var order = commands.map(\.id)
        order.swapAt(index, neighbor)
        applyOrder(order)
        customizationChanged()
    }

    override func layout() {
        super.layout()
        let available = max(0, bounds.width - 16)
        let visible = commands.indices.filter { commands[$0].visible }
        let fullWidth = visible.reduce(CGFloat.zero) { $0 + commands[$1].width } + CGFloat(max(0, visible.count - 1)) * gap + 12
        let needsOverflow = fullWidth > available
        // Keep More reachable first, then retain base commands before context commands.
        // Retention priority never changes the configured order within either group.
        let priority = visible.filter { commands[$0].id == .more }
            + visible.filter { !commands[$0].context && commands[$0].id != .more }
            + visible.filter { commands[$0].context }
        var retained = Set<Int>()
        var used: CGFloat = 0
        let budget = needsOverflow ? max(0, available - buttonWidth - gap - 12) : available
        for index in priority {
            let width = commands[index].width + (retained.isEmpty ? 0 : gap)
            if !needsOverflow || used + width <= budget {
                retained.insert(index)
                used += width
            }
        }
        overflowIndices = visible.filter { !retained.contains($0) }
        for index in commands.indices { commands[index].button.isHidden = !retained.contains(index) }
        let left = visible.filter { retained.contains($0) && commands[$0].context }
        let right = visible.filter { retained.contains($0) && !commands[$0].context }
        let y = max(0, (bounds.height - 28) / 2)
        var leftX: CGFloat = 8
        let leftFrames = left.map { index in
            let frame = NSRect(x: leftX, y: y, width: commands[index].width, height: 28)
            leftX = frame.maxX + gap
            return frame
        }
        overflowButton.isHidden = overflowIndices.isEmpty
        let overflowWidth: CGFloat = overflowIndices.isEmpty ? 0 : buttonWidth + gap
        let rightWidth = right.reduce(CGFloat.zero) { $0 + commands[$1].width } + CGFloat(max(0, right.count - 1)) * gap
        var rightX = bounds.width - 8 - overflowWidth - rightWidth
        let rightFrames = right.map { index in
            let frame = NSRect(x: rightX, y: y, width: commands[index].width, height: 28)
            rightX = frame.maxX + gap
            return frame
        }
        let overflowFrame = NSRect(x: max(0, bounds.width - 8 - buttonWidth), y: y,
                                   width: min(buttonWidth, bounds.width), height: min(28, bounds.height))
        layoutBackdrop(contextBackdrop, around: leftFrames)
        layoutBackdrop(baseBackdrop, around: rightFrames + (overflowButton.isHidden ? [] : [overflowFrame]))
        let overlap = contextBackdrop.frame.intersection(baseBackdrop.frame)
        if !contextBackdrop.isHidden && !baseBackdrop.isHidden && !overlap.isEmpty {
            // Share a narrow inter-group gap without changing which commands overflow.
            let split = overlap.midX
            contextBackdrop.frame.size.width = split - contextBackdrop.frame.minX
            let baseFrame = baseBackdrop.frame
            baseBackdrop.frame = NSRect(x: split, y: baseFrame.minY,
                                       width: baseFrame.maxX - split, height: baseFrame.height)
        }
        for (backdrop, indices, frames) in [(contextBackdrop, left, leftFrames), (baseBackdrop, right, rightFrames)] {
            for (index, frame) in zip(indices, frames) {
                commands[index].button.frame = backdrop.contentView.convert(frame, from: self)
            }
        }
        overflowButton.frame = baseBackdrop.contentView.convert(overflowFrame, from: self)
        rebuildOverflow()
    }

    private func layoutBackdrop(_ backdrop: ChromeGlassBackdrop, around groupFrames: [NSRect]) {
        let frames = groupFrames.filter { !$0.isEmpty }
        guard let first = frames.first else {
            backdrop.isHidden = true
            backdrop.frame = .zero
            return
        }
        let group = frames.dropFirst().reduce(first) { $0.union($1) }
        let frame = group.insetBy(dx: -4, dy: -4).intersection(bounds)
        backdrop.frame = frame.isEmpty ? .zero : frame
        backdrop.isHidden = frame.isEmpty
    }

    private func rebuildOverflow() {
        overflowMenu.removeAllItems()
        var previousContext: Bool?
        for index in overflowIndices {
            let command = commands[index]
            if let previousContext, previousContext != command.context { overflowMenu.addItem(.separator()) }
            previousContext = command.context
            let item = NSMenuItem(title: command.title, action: command.button.action, keyEquivalent: "")
            item.target = command.button.target
            item.tag = index
            item.representedObject = command.id.rawValue
            item.image = command.button.image
            item.isEnabled = command.button.isEnabled
            if let menu = command.menu {
                if command.id == .layout, chooseLayout != nil {
                    item.target = self
                    item.action = #selector(showOverflowLayout(_:))
                } else {
                    // A copy avoids detaching a caller-owned menu from its existing parent.
                    item.submenu = menu.copy() as? NSMenu
                    item.action = nil
                }
            }
            overflowMenu.addItem(item)
        }
        if !overflowMenu.items.isEmpty { overflowMenu.addItem(.separator()) }
        overflowMenu.addItem(withTitle: "Customize Toolbar…", action: #selector(customize(_:)), keyEquivalent: "").target = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === overflowMenu else { return }
        validateOverflowActions()
    }

    private func validateOverflowActions() {
        // Layout can run before the owning window has finished constructing its panes.
        for item in overflowMenu.items {
            guard let id = item.representedObject as? String,
                  let command = commands.first(where: { $0.id.rawValue == id }) else { continue }
            item.isEnabled = command.button.isEnabled
            if item.submenu == nil, let validator = item.target as? NSMenuItemValidation {
                item.isEnabled = item.isEnabled && validator.validateMenuItem(item)
            }
        }
    }

    @objc private func showMenu(_ sender: NSButton) {
        let command = commands[sender.tag]
        guard sender.isEnabled else { return }
        if command.id == .layout, let chooseLayout { chooseLayout(sender); return }
        command.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func showOverflowLayout(_ sender: NSMenuItem) {
        guard sender.isEnabled else { return }
        chooseLayout?(overflowButton)
    }

    @objc private func showOverflow(_ sender: NSButton) {
        rebuildOverflow()
        validateOverflowActions()
        overflowMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }
}
