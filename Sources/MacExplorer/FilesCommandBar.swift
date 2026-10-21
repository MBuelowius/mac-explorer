import AppKit

/// AppKit port of Files.App/UserControls/Toolbar.xaml and Toolbar.xaml.cs.
/// The vendored XAML remains the source reference; command execution belongs to ExplorerWindow.
@MainActor
final class FilesCommandBar: NSView {
    var chooseLayout: ((NSView) -> Void)?

    private struct Command {
        let title: String
        let button: NSButton
        let menu: NSMenu?
        let context: Bool
        let width: CGFloat
        var visible = true
    }

    private var commands: [Command] = []
    private var hiddenCommands = Set(UserDefaults.standard.stringArray(forKey: "hiddenFileCommands") ?? [])
    private var lastState = (location: false, selection: 0, paste: false, busy: false)
    private let contextBackdrop = ChromeGlassBackdrop(cornerRadius: 12)
    private let baseBackdrop = ChromeGlassBackdrop(cornerRadius: 12)
    private let overflowMenu = NSMenu(title: "More Commands")
    private let overflowButton = NSButton()
    private weak var actionTarget: AnyObject?
    private var overflowIndices: [Int] = []
    private let buttonWidth: CGFloat = 32
    private let gap: CGFloat = 4

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 40) }

    init(target: AnyObject, newMenu: NSMenu, sortMenu: NSMenu, filterMenu: NSMenu,
         viewMenu: NSMenu, moreMenu: NSMenu) {
        actionTarget = target
        super.init(frame: .zero)
        addSubview(contextBackdrop)
        addSubview(baseBackdrop)
        // Toolbar.xaml: ContextCommandBar; Toolbar.xaml.cs: PopulateToolbarItems,
        // GetActiveToolbarContexts and CreateToolbarElement bind visibility and executability.
        add("New", symbol: "plus", menu: newMenu, context: true)
        add("Cut", symbol: "scissors", action: "cut:", context: true)
        add("Copy", symbol: "doc.on.doc", action: "copy:", context: true)
        add("Paste", symbol: "doc.on.clipboard", action: "paste:", context: true)
        add("Rename", symbol: "pencil", action: "renameItem:", context: true)
        add("Share", symbol: "square.and.arrow.up", action: "shareItems:", context: true)
        add("Trash", symbol: "trash", action: "trashItems:", context: true)
        // Toolbar.xaml: BaseCommandBar / ArrangementOptions, FilterHeader,
        // LayoutOptionsButton and PreviewPane. Dual Pane and More use host menus/actions.
        let selectionMenu = NSMenu(title: "Selection")
        for (title, action) in [("Select All", "selectAllItems:"), ("Invert Selection", "invertSelection:"), ("Clear Selection", "clearSelection:")] {
            selectionMenu.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: "").target = target
        }
        add("Selection", symbol: "checklist", menu: selectionMenu)
        add("Sort", symbol: "arrow.up.arrow.down", menu: sortMenu)
        add("Filter", symbol: "line.3.horizontal.decrease", menu: filterMenu)
        add("Layout", symbol: "square.grid.2x2", menu: viewMenu)
        add("Preview", symbol: "sidebar.right", action: "togglePreviewPane:")
        add("Dual Pane", symbol: "rectangle.split.2x1", action: "toggleDualPane:")
        add("More", symbol: "ellipsis", menu: moreMenu)

        configure(overflowButton, title: "More Commands", symbol: "chevron.down")
        overflowButton.target = self
        overflowButton.action = #selector(showOverflow(_:))
        baseBackdrop.contentView.addSubview(overflowButton)
        // These are state snapshots, not responder-chain commands. AppKit must not
        // re-enable a disabled Cut/Paste/Rename when opening dynamic overflow.
        overflowMenu.autoenablesItems = false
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
        button.identifier = NSUserInterfaceItemIdentifier(title)
    }

    private func add(_ title: String, symbol: String, action: String? = nil,
                     menu: NSMenu? = nil, context: Bool = false) {
        let button = NSButton()
        configure(button, title: title, symbol: symbol)
        button.tag = commands.count
        if menu != nil {
            button.target = self
            button.action = #selector(showMenu(_:))
        } else {
            button.target = actionTarget
            button.action = action.map(NSSelectorFromString)
        }
        commands.append(Command(title: title, button: button, menu: menu, context: context,
                                width: title == "New" ? 72 : buttonWidth))
        (context ? contextBackdrop : baseBackdrop).contentView.addSubview(button)
    }

    func update(hasLocation: Bool, selectionCount: Int, canPaste: Bool, isOperating: Bool) {
        lastState = (hasLocation, selectionCount, canPaste, isOperating)
        for index in commands.indices {
            let title = commands[index].title
            let selected = selectionCount > 0
            switch title {
            case "Cut", "Copy", "Share", "Trash": commands[index].visible = hasLocation && selected
            case "Rename": commands[index].visible = hasLocation && selectionCount == 1
            default: commands[index].visible = !commands[index].context || hasLocation
            }
            if hiddenCommands.contains(title) { commands[index].visible = false }
            switch title {
            case "New": commands[index].button.isEnabled = hasLocation && !isOperating
            case "Paste": commands[index].button.isEnabled = hasLocation && canPaste && !isOperating
            case "Cut", "Trash": commands[index].button.isEnabled = hasLocation && selected && !isOperating
            case "Rename": commands[index].button.isEnabled = hasLocation && selectionCount == 1 && !isOperating
            case "Copy", "Share": commands[index].button.isEnabled = hasLocation && selected
            case "Selection", "Sort", "Filter", "Layout": commands[index].button.isEnabled = hasLocation
            default: commands[index].button.isEnabled = true
            }
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func showCustomizationMenu(relativeTo anchor: NSView) {
        let menu = NSMenu(title: "Visible Commands")
        menu.autoenablesItems = false
        for command in commands where command.title != "More" {
            let item = menu.addItem(withTitle: command.title, action: #selector(toggleCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.title
            item.state = hiddenCommands.contains(command.title) ? .off : .on
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Restore Default Commands", action: #selector(resetCommands(_:)), keyEquivalent: "").target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.maxY), in: anchor)
    }
    @objc private func customize(_ sender: Any?) { showCustomizationMenu(relativeTo: self) }
    @objc private func toggleCommand(_ sender: NSMenuItem) {
        let title = sender.representedObject as! String
        if hiddenCommands.contains(title) { hiddenCommands.remove(title) } else { hiddenCommands.insert(title) }
        UserDefaults.standard.set(Array(hiddenCommands).sorted(), forKey: "hiddenFileCommands")
        update(hasLocation: lastState.location, selectionCount: lastState.selection, canPaste: lastState.paste, isOperating: lastState.busy)
    }
    @objc private func resetCommands(_ sender: Any?) {
        hiddenCommands = []
        UserDefaults.standard.removeObject(forKey: "hiddenFileCommands")
        update(hasLocation: lastState.location, selectionCount: lastState.selection, canPaste: lastState.paste, isOperating: lastState.busy)
    }

    override func layout() {
        super.layout()
        let available = max(0, bounds.width - 16)
        let visible = commands.indices.filter { commands[$0].visible }
        let fullWidth = visible.reduce(CGFloat.zero) { $0 + commands[$1].width } + CGFloat(max(0, visible.count - 1)) * gap + 12
        let needsOverflow = fullWidth > available
        // Match ContextCommandBar.IsDynamicOverflowEnabled: retain base commands
        // first, then move context commands into a native menu rather than clipping.
        let priority = visible.filter { !commands[$0].context } + visible.filter { commands[$0].context }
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
            item.image = command.button.image
            item.isEnabled = command.button.isEnabled
            if let menu = command.menu {
                if command.title == "Layout", chooseLayout != nil {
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
    }

    @objc private func showMenu(_ sender: NSButton) {
        let command = commands[sender.tag]
        guard sender.isEnabled else { return }
        if command.title == "Layout", let chooseLayout { chooseLayout(sender); return }
        command.menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func showOverflowLayout(_ sender: NSMenuItem) {
        chooseLayout?(overflowButton)
    }

    @objc private func showOverflow(_ sender: NSButton) {
        rebuildOverflow()
        overflowMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }
}
