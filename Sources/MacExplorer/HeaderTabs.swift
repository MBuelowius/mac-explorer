import AppKit

@MainActor
private final class TabStrip: NSView {
    var hover: ((NSPoint?) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover?(convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { hover?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover?(nil) }
}

@MainActor
private final class DocumentTabButton: NSButton {
    var selected = false
    var dropTarget = false { didSet { needsDisplay = true } }
    var navigate: ((Int) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            NSColor.quaternaryLabelColor.setFill()
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 0), xRadius: 6, yRadius: 6)
            shape.fill()
            NSRect(x: 1, y: 0, width: bounds.width - 2, height: 6).fill()
        } else if !selected {
            NSColor.separatorColor.setFill()
            NSRect(x: bounds.maxX - 1, y: 7, width: 1, height: bounds.height - 14).fill()
        }
        if dropTarget {
            NSColor.controlAccentColor.setFill()
            NSRect(x: 4, y: 0, width: bounds.width - 8, height: 2).fill()
        }
        super.draw(dirtyRect)
    }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: event); return }
        switch event.keyCode {
        case 123: navigate?(-1)
        case 124: navigate?(1)
        case 115: navigate?(-Int.max)
        case 119: navigate?(Int.max)
        default: super.keyDown(with: event)
        }
    }
}

@MainActor
final class HeaderTabs: NSView, NSMenuDelegate {
    private let scroll = NSScrollView()
    private let document = TabStrip()
    private let selectionGlass = ChromeGlassBackdrop(cornerRadius: 8)
    private let tabMenu = NSMenu()
    private let insertion = NSView()
    private let add = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New tab")!, target: nil, action: #selector(ExplorerApp.newTab(_:)))
    private let allTabs = NSPopUpButton(frame: .zero, pullsDown: true)
    private var closeButtons: [NSButton] = []
    private var tabButtons: [NSButton] = []
    private var tabFrames: [NSRect] = []
    private var laidOutWidth: CGFloat = -1
    private var windows: [NSWindow] = []
    private var selectedWindow: NSWindow!
    private var mouseMonitor: Any?
    private var pendingDrag: (segment: Int, start: NSPoint)?
    private var drag: (id: UUID, offset: NSPoint, panel: NSPanel)?
    private var contextTab: ExplorerWindow?
    private var fileHover: Task<Void, Never>?
    private var fileTarget: UUID?
    private var lastTabScroll: TimeInterval = 0
    var sidebarWidth: CGFloat = 210 {
        didSet {
            laidOutWidth = -1
            needsLayout = true
        }
    }
    var allowsTabDragging = true
    private var application: ExplorerApp { NSApp.delegate as! ExplorerApp }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        document.setAccessibilityElement(true)
        document.setAccessibilityRole(.tabGroup)
        document.setAccessibilityLabel("Folder tabs")
        document.addSubview(selectionGlass)
        document.hover = { [weak self] point in self?.updateCloseButtons(at: point) }
        tabMenu.delegate = self
        scroll.documentView = document
        add.bezelStyle = .accessoryBarAction
        add.borderShape = .circle
        add.showsBorderOnlyWhileMouseInside = true
        add.controlSize = .regular
        add.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        add.setAccessibilityLabel("New tab")
        add.toolTip = "New tab — Command-T"
        allTabs.bezelStyle = .accessoryBarAction
        allTabs.borderShape = .circle
        allTabs.showsBorderOnlyWhileMouseInside = true
        allTabs.controlSize = .small
        allTabs.setAccessibilityLabel("Tab actions")
        allTabs.toolTip = "Tab actions and open tabs"
        allTabs.menu = NSMenu(title: "All Tabs")
        allTabs.menu!.delegate = self
        let allTabsLabel = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        allTabsLabel.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        allTabs.menu!.addItem(allTabsLabel)
        (allTabs.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        for child in [scroll, allTabs, add] { addSubview(child) }
        insertion.wantsLayer = true
        insertion.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        insertion.isHidden = true
        addSubview(insertion)
        registerForDraggedTypes([.fileURL])
        // Title-bar chrome handles mouse events before accessory controls receive them.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53, self.drag != nil || self.pendingDrag != nil {
                self.cancelDrag()
                return nil
            }
            guard event.window === self.window else { return event }
            let documentPoint = self.document.convert(event.locationInWindow, from: nil)
            let insideTabs = self.scroll.bounds.contains(self.scroll.convert(event.locationInWindow, from: nil))
            if event.type == .scrollWheel, self.scroll.bounds.contains(self.scroll.convert(event.locationInWindow, from: nil)), abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
                if event.timestamp - self.lastTabScroll > 0.18, event.scrollingDeltaY != 0,
                   let index = self.windows.firstIndex(where: { $0 === self.selectedWindow }) {
                    self.lastTabScroll = event.timestamp
                    let reversed = UserDefaults.standard.bool(forKey: "reverseTabScrollDirection")
                    self.navigateTabs(from: index, offset: (event.scrollingDeltaY > 0) != reversed ? 1 : -1)
                }
                return nil
            }
            if self.drag == nil, self.pendingDrag == nil, self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                let controls: [NSButton] = (insideTabs ? self.closeButtons : []) + [self.allTabs, self.add]
                if let button = controls.first(where: { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) && $0.visibleRect.contains($0.convert(event.locationInWindow, from: nil)) }) {
                    if event.type == .leftMouseDown { button.mouseDown(with: event); return nil }
                    if event.type == .rightMouseDown || event.type == .otherMouseDown { return event }
                }
            }
            if event.type == .leftMouseDragged {
                if let pending = self.pendingDrag {
                    let point = event.locationInWindow
                    if hypot(point.x - pending.start.x, point.y - pending.start.y) >= 5 { self.beginDrag(pending.segment, start: pending.start) }
                }
                if self.drag != nil { self.moveDrag(to: self.window!.convertPoint(toScreen: event.locationInWindow)); return nil }
            }
            if event.type == .leftMouseUp {
                if self.drag != nil { self.finishDrag(at: self.window!.convertPoint(toScreen: event.locationInWindow)); return nil }
                if let pending = self.pendingDrag {
                    self.pendingDrag = nil
                    self.tabButtons[pending.segment].highlight(false)
                    if self.segment(at: documentPoint) == pending.segment { self.tabButtons[pending.segment].performClick(nil) }
                    return nil
                }
            }
            guard insideTabs,
                  let segment = self.segment(at: documentPoint) else {
                let point = self.convert(event.locationInWindow, from: nil)
                let captionInset = self.trafficLightInset
                if self.bounds.contains(point), point.x >= captionInset, self.drag == nil, self.pendingDrag == nil {
                    if event.type == .leftMouseDown, let window = self.window {
                        WindowChromeView.handleTitlebarClick(event, window: window)
                        return nil
                    }
                    if event.type == .otherMouseDown, event.buttonNumber == 2 {
                        self.application.newTab(nil)
                        return nil
                    }
                }
                return event
            }
            switch event.type {
            case .leftMouseDown:
                self.window?.makeFirstResponder(self.tabButtons[segment])
                self.pendingDrag = (segment, event.locationInWindow)
                self.tabButtons[segment].highlight(true)
            case .rightMouseDown:
                self.contextTab = self.application.controllers.first { $0.window === self.windows[segment] }
                NSMenu.popUpContextMenu(self.tabMenu, with: event, for: self.document)
            case .otherMouseDown where event.buttonNumber == 2: self.windows[segment].performClose(nil)
            default: return event
            }
            return nil
        }
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    private var trafficLightInset: CGFloat {
        guard let window, !window.styleMask.contains(.fullScreen) else { return 8 }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }.filter { !$0.isHidden }
        return buttons.map { convert($0.bounds, from: $0).maxX + 12 }.max() ?? 8
    }

    func updateActivation() {
        tabButtons.forEach { $0.needsDisplay = true }
    }

    override func layout() {
        if let window {
            // Reserve the native traffic-light area when tabs extend into the titlebar.
            let origin = convert(.zero, to: nil).x
            let width = window.frame.width - origin
            if abs(frame.width - width) > 0.5 { frame.size.width = width }
            let start = trafficLightInset
            let rowY = max(0, (bounds.height - 32) / 2)
            allTabs.isHidden = !(UserDefaults.standard.object(forKey: "showTabActions") as? Bool ?? true)
            allTabs.frame = NSRect(x: start, y: rowY + 1, width: 30, height: 30)
            let tabsStart = start + (allTabs.isHidden ? 0 : 34)
            scroll.frame = NSRect(x: tabsStart, y: rowY, width: max(0, bounds.width - tabsStart - 46), height: 32)
        }
        super.layout()
        if abs(scroll.contentSize.width - laidOutWidth) > 0.5, !windows.isEmpty {
            arrangeTabs()
            if let index = windows.firstIndex(where: { $0 === selectedWindow }) { document.scrollToVisible(tabFrames[index]) }
        }
        allTabs.isHidden = !(UserDefaults.standard.object(forKey: "showTabActions") as? Bool ?? true)
    }

    func update(windows: [NSWindow], selected: NSWindow) {
        if pendingDrag != nil { cancelDrag() }
        let focusedTab = tabButtons.firstIndex { $0 === window?.firstResponder }.map { self.windows[$0] }
        let focusedClose = closeButtons.first { $0 === window?.firstResponder }.map { self.windows[$0.tag] }
        self.windows = windows
        selectedWindow = selected
        tabButtons.forEach { $0.removeFromSuperview() }
        closeButtons.forEach { $0.removeFromSuperview() }
        tabButtons = []
        closeButtons = []
        tabFrames = []
        let font = NSFont.systemFont(ofSize: 12)
        for (index, window) in windows.enumerated() {
            let button = DocumentTabButton(frame: .zero)
            button.selected = window === selected
            button.navigate = { [weak self] offset in self?.navigateTabs(from: index, offset: offset) }
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .accessoryBar
            button.isBordered = false
            button.focusRingType = .exterior
            button.showsBorderOnlyWhileMouseInside = window !== selected
            button.borderShape = .roundedRectangle
            button.contentTintColor = window === selected ? .labelColor : .secondaryLabelColor
            button.controlSize = .regular
            button.font = window === selected ? .systemFont(ofSize: 12, weight: .semibold) : font
            button.alignment = .left
            button.lineBreakMode = .byTruncatingMiddle
            button.imagePosition = .imageLeading
            button.imageHugsTitle = false
            button.target = self
            button.action = #selector(selectTab(_:))
            button.menu = tabMenu
            button.tag = index
            button.setAccessibilityRole(.radioButton)
            button.setAccessibilityValue(window === selected ? 1 : 0)
            let folder = application.controllers.first { $0.window === window }?.history.current
            let scope = application.controllers.first { $0.window === window }?.history.location.scopedTag
            let companionScope = application.controllers.first { $0.window === window }?.companion?.route.scopedTag
            let icon = NSImage(systemSymbolName: scope != nil || companionScope != nil ? "tag" : folder == nil ? "house" : "folder", accessibilityDescription: nil)!
            icon.size = NSSize(width: 14, height: 14)
            button.image = icon
            let path = ([scope?.scopeDescription ?? folder?.path ?? "Home"] + [companionScope?.scopeDescription].compactMap { $0 }).joined(separator: "\n")
            button.toolTip = path + "\nDrag to reorder or move to another window"
            button.setAccessibilityLabel(window.title)
            button.setAccessibilityHelp("Use Left and Right Arrow to select a tab, or Home and End to select the first or last tab.")
            document.addSubview(button)
            tabButtons.append(button)
            if UserDefaults.standard.object(forKey: "showTabCloseButtons") as? Bool ?? true {
                let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close \(window.title)")!, target: self, action: #selector(closeTab(_:)))
                close.tag = index
                close.bezelStyle = .accessoryBarAction
                close.borderShape = .circle
                close.showsBorderOnlyWhileMouseInside = true
                close.controlSize = .small
                close.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
                close.toolTip = "Close \(window.title)"
                close.setAccessibilityLabel("Close \(window.title)")
                document.addSubview(close)
                closeButtons.append(close)
            }
        }
        arrangeTabs()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if let index = windows.firstIndex(where: { $0 === selected }) { document.scrollToVisible(tabFrames[index]) }
        if let focusedTab, let index = windows.firstIndex(where: { $0 === focusedTab }) {
            window?.makeFirstResponder(tabButtons[index])
        } else if let focusedClose, let index = windows.firstIndex(where: { $0 === focusedClose }),
                  let button = closeButtons.first(where: { $0.tag == index && !$0.isHidden }) {
            window?.makeFirstResponder(button)
        }
    }

    private func arrangeTabs() {
        let available = max(0, scroll.contentSize.width)
        laidOutWidth = available
        let maximum = max(100, min(220, available / CGFloat(max(1, windows.count))))
        tabFrames = []
        var x: CGFloat = 0
        for (index, button) in tabButtons.enumerated() {
            let font = button.font!
            let title = windows[index].title
            let titleWidth = (title as NSString).size(withAttributes: [.font: font]).width
            let rect = NSRect(x: x, y: 1, width: min(maximum, max(120, titleWidth + 64)), height: 30)
            button.frame = rect
            button.title = tabTitle(title, width: rect.width - 64, font: font)
            tabFrames.append(rect)
            x = rect.maxX
        }
        for button in closeButtons {
            let rect = tabFrames[button.tag]
            button.frame = NSRect(x: rect.maxX - 30, y: rect.midY - 12, width: 24, height: 24)
        }
        document.frame = NSRect(x: 0, y: 0, width: x, height: 32)
        if let index = windows.firstIndex(where: { $0 === selectedWindow }) {
            selectionGlass.frame = tabFrames[index].insetBy(dx: 1, dy: 0)
            selectionGlass.isHidden = false
        } else { selectionGlass.isHidden = true }
        add.frame = NSRect(x: scroll.frame.minX + min(x, available) + 4, y: scroll.frame.minY + 1, width: 30, height: 30)
        updateCloseButtons(at: nil)
    }

    private func updateCloseButtons(at point: NSPoint?) {
        for button in closeButtons {
            let hovered = point.map { tabFrames[button.tag].contains($0) } ?? false
            button.isHidden = windows[button.tag] !== selectedWindow && !hovered
        }
    }

    private func tabTitle(_ title: String, width: CGFloat, font: NSFont) -> String {
        guard (title as NSString).size(withAttributes: [.font: font]).width > width else { return title }
        let characters = Array(title)
        for count in stride(from: characters.count - 1, through: 0, by: -1) {
            let label = String(characters.prefix((count + 1) / 2)) + "…" + String(characters.suffix(count / 2))
            if (label as NSString).size(withAttributes: [.font: font]).width <= width { return label }
        }
        return "…"
    }

    private func navigateTabs(from index: Int, offset: Int) {
        guard !windows.isEmpty else { return }
        let next = offset == -Int.max ? 0 : offset == Int.max ? windows.count - 1 : max(0, min(windows.count - 1, index + offset))
        application.selectWindow(windows[next])
        let header = application.controllers.first { $0.window === windows[next] }?.headerTabs
        if let header, header.tabButtons.indices.contains(next) { windows[next].makeFirstResponder(header.tabButtons[next]) }
    }

    private func segment(at point: NSPoint) -> Int? { tabFrames.firstIndex { $0.contains(point) } }
    @objc private func selectTab(_ sender: NSButton) { navigateTabs(from: sender.tag, offset: 0) }
    @objc private func closeTab(_ sender: NSButton) { windows[sender.tag].performClose(sender) }
    @objc private func selectListedTab(_ sender: NSMenuItem) { application.selectWindow(sender.representedObject as! NSWindow) }
    func stopTracking() {
        cancelDrag()
        fileHover?.cancel()
        fileTarget = nil
        contextTab = nil
        tabMenu.removeAllItems()
        allTabs.menu?.removeAllItems()
        windows = []
        selectedWindow = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor); self.mouseMonitor = nil }
    }
    private func droppedFolders(_ info: any NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
    private func isOverAdd(_ info: any NSDraggingInfo) -> Bool { add.frame.contains(convert(info.draggingLocation, from: nil)) }
    private func clearFileHover() {
        fileHover?.cancel()
        fileTarget = nil
        tabButtons.compactMap { $0 as? DocumentTabButton }.forEach { $0.dropTarget = false }
    }
    private func fileDropTarget(_ info: any NSDraggingInfo) -> ExplorerWindow? {
        guard let segment = segment(at: document.convert(info.draggingLocation, from: nil)), scroll.bounds.contains(scroll.convert(info.draggingLocation, from: nil)) else { return nil }
        return application.controllers.first { $0.window === windows[segment] && $0.history.current != nil }
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        scrollDuringDrag(at: sender.draggingLocation)
        if isOverAdd(sender) {
            clearFileHover()
            return droppedFolders(sender).isEmpty ? [] : .link
        }
        guard let target = fileDropTarget(sender), !application.isOperating else { clearFileHover(); return [] }
        for (index, button) in tabButtons.enumerated() { (button as? DocumentTabButton)?.dropTarget = windows[index] === target.window }
        if fileTarget != target.id {
            fileHover?.cancel()
            fileTarget = target.id
            fileHover = Task { [weak self, weak target] in
                do {
                    try await Task.sleep(for: .milliseconds(750))
                    guard let self, let target, self.fileTarget == target.id else { return }
                    self.application.selectWindow(target.window!)
                } catch is CancellationError { return }
                catch { target?.showError(error) }
            }
        }
        return sender.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { clearFileHover() }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { isOverAdd(sender) ? !droppedFolders(sender).isEmpty : fileDropTarget(sender) != nil }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        clearFileHover()
        if isOverAdd(sender) {
            let folders = droppedFolders(sender)
            folders.forEach { application.openLocation($0, tab: true) }
            return !folders.isEmpty
        }
        guard let target = fileDropTarget(sender), let folder = target.history.current,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
        target.secondaryIsActive = false
        return application.dropFiles(urls, into: target, folder: folder, modifiers: NSEvent.modifierFlags, sourceMask: sender.draggingSourceOperationMask)
    }
    private func beginDrag(_ segment: Int, start: NSPoint) {
        guard allowsTabDragging else { return }
        let controller = application.controllers.first { $0.window === windows[segment] }!
        let rect = tabFrames[segment]
        tabButtons[segment].highlight(false)
        let image = NSImage(size: rect.size)
        if let bitmap = document.bitmapImageRepForCachingDisplay(in: rect) { document.cacheDisplay(in: rect, to: bitmap); image.addRepresentation(bitmap) }
        let frame = window!.convertToScreen(document.convert(rect, to: nil))
        let point = window!.convertPoint(toScreen: start)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        let preview = NSImageView(frame: NSRect(origin: .zero, size: rect.size))
        preview.image = image
        preview.autoresizingMask = [.width, .height]
        panel.contentView = preview
        drag = (controller.id, NSPoint(x: point.x - frame.minX, y: point.y - frame.minY), panel)
        pendingDrag = nil
        NSCursor.closedHand.push()
        panel.orderFront(nil)
    }
    private func moveDrag(to point: NSPoint) {
        guard let drag else { return }
        drag.panel.setFrameOrigin(NSPoint(x: point.x - drag.offset.x, y: point.y - drag.offset.y))
        application.controllers.forEach { $0.headerTabs.insertion.isHidden = true }
        application.controllers.forEach { $0.hidePaneDrop() }
        if let target = dropWindow(at: point) {
            let location = target.window!.convertPoint(fromScreen: point)
            target.headerTabs.scrollDuringDrag(at: location)
            target.headerTabs.showInsertion(at: location, excluding: drag.id)
        } else if let target = paneDropWindow(at: point, excluding: drag.id) {
            target.showPaneDrop(at: point)
        }
    }
    private func finishDrag(at point: NSPoint) {
        let id = drag!.id
        if let paneTarget = paneDropWindow(at: point, excluding: id), let source = application.controllers.first(where: { $0.id == id }) {
            cancelDrag()
            paneTarget.acceptTabInPane(source, at: point)
            return
        }
        let target = dropWindow(at: point)
        let before = target.flatMap { $0.headerTabs.insertionTarget(at: $0.window!.convertPoint(fromScreen: point), excluding: id) }
        cancelDrag()
        if let target { _ = application.moveTab(id, into: target.group, before: before?.id) }
        else { application.detach(id, at: point) }
    }
    private func cancelDrag() {
        if let pendingDrag { tabButtons[pendingDrag.segment].highlight(false) }
        pendingDrag = nil
        if let drag { drag.panel.close(); NSCursor.pop() }
        drag = nil
        application.controllers.forEach { $0.headerTabs.insertion.isHidden = true }
        application.controllers.forEach { $0.hidePaneDrop() }
    }
    private func paneDropWindow(at point: NSPoint, excluding id: UUID) -> ExplorerWindow? {
        for window in NSApp.orderedWindows where window.isVisible && window.frame.contains(point) {
            guard let controller = application.controllers.first(where: { $0.window === window }), controller.id != id else { continue }
            let view = controller.paneSplit.view
            let local = view.convert(window.convertPoint(fromScreen: point), from: nil)
            let usable = view.bounds.insetBy(dx: 8, dy: 8)
            if usable.contains(local), local.y < usable.maxY - view.safeAreaInsets.top { return controller }
        }
        return nil
    }
    private func dropWindow(at point: NSPoint) -> ExplorerWindow? {
        for window in NSApp.orderedWindows where window.isVisible && window.frame.contains(point) {
            guard let controller = application.controllers.first(where: { $0.window === window }) else { continue }
            let header = controller.headerTabs
            let region = NSRect(x: 0, y: header.scroll.frame.minY, width: header.bounds.width, height: header.scroll.frame.height)
            return region.contains(header.convert(window.convertPoint(fromScreen: point), from: nil)) ? controller : nil
        }
        return nil
    }
    private func insertionTarget(at location: NSPoint, excluding id: UUID) -> ExplorerWindow? {
        let point = document.convert(location, from: nil)
        for (index, window) in windows.enumerated() {
            let controller = application.controllers.first { $0.window === window }!
            if controller.id != id, point.x < tabFrames[index].midX { return controller }
        }
        return nil
    }
    private func showInsertion(at location: NSPoint, excluding id: UUID) {
        let before = insertionTarget(at: location, excluding: id)
        let index = before.flatMap { target in windows.firstIndex { $0 === target.window } }
        let x = index.map { tabFrames[$0].minX } ?? document.bounds.maxX
        let point = convert(NSPoint(x: x, y: 1), from: document)
        insertion.frame = NSRect(x: max(scroll.frame.minX, min(point.x, scroll.frame.maxX - 2)), y: point.y, width: 2, height: 30)
        insertion.isHidden = false
    }
    private func scrollDuringDrag(at location: NSPoint) {
        let point = scroll.convert(location, from: nil)
        guard scroll.bounds.contains(point) else { return }
        let visible = scroll.contentView.bounds
        let delta: CGFloat = point.x < scroll.bounds.minX + 24 ? -18 : point.x > scroll.bounds.maxX - 24 ? 18 : 0
        guard delta != 0 else { return }
        let x = max(0, min(visible.minX + delta, document.bounds.width - visible.width))
        scroll.contentView.scroll(to: NSPoint(x: x, y: visible.minY))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === allTabs.menu {
            menu.removeAllItems()
            let label = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            label.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
            menu.addItem(label)
            menu.addItem(withTitle: "New Window", action: #selector(ExplorerApp.newWindow(_:)), keyEquivalent: "").target = application
            menu.addItem(withTitle: "New Tab", action: #selector(ExplorerApp.newTab(_:)), keyEquivalent: "").target = application
            menu.addItem(withTitle: "Reopen Closed Tab", action: #selector(ExplorerApp.reopenTab(_:)), keyEquivalent: "").target = application
            if let controller = application.controllers.first(where: { $0.window === selectedWindow }) {
                menu.addItem(withTitle: controller.isCompactOverlay ? "Exit Compact Overlay" : "Enter Compact Overlay", action: #selector(ExplorerWindow.toggleCompactOverlay(_:)), keyEquivalent: "").target = controller
                menu.addItem(withTitle: controller.companion == nil ? "Add Pane" : "Close Secondary Pane", action: #selector(ExplorerWindow.toggleDualPane(_:)), keyEquivalent: "").target = controller
                if controller.companion != nil {
                    for (title, action) in [("Arrange Panes Side by Side", #selector(ExplorerWindow.arrangePanesVertically(_:))), ("Arrange Panes Top and Bottom", #selector(ExplorerWindow.arrangePanesHorizontally(_:))), ("Swap Panes", #selector(ExplorerWindow.swapPanes(_:)))] {
                        menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = controller
                    }
                }
            }
            menu.addItem(.separator())
            for window in windows {
                let controller = application.controllers.first { $0.window === window }!
                let path = controller.history.current
                let title = path.map { "\(window.title) — \($0.deletingLastPathComponent().path)" } ?? window.title
                let item = menu.addItem(withTitle: title, action: #selector(selectListedTab(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = window
                item.state = window === selectedWindow ? .on : .off
                item.toolTip = ([controller.history.location.scopedTag?.scopeDescription ?? path?.path ?? "Home"]
                    + [controller.companion?.route.scopedTag?.scopeDescription].compactMap { $0 }).joined(separator: "\n")
            }
            return
        }
        if contextTab == nil { contextTab = application.controllers.first { $0.window === selectedWindow } }
        menu.removeAllItems()
        menu.addItem(withTitle: "New Tab", action: #selector(ExplorerApp.newTab(_:)), keyEquivalent: "").target = application
        for (title, action) in [("Duplicate Tab", #selector(duplicateContext(_:))), ("Move Tab to New Window", #selector(detachContext(_:))),
            ("Close Tab", #selector(closeContext(_:))), ("Close Tabs to the Left", #selector(closeLeft(_:))), ("Close Other Tabs", #selector(closeOthers(_:))), ("Close Tabs to the Right", #selector(closeRight(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = contextTab
            if action == #selector(detachContext(_:)) { item.isEnabled = windows.count > 1 }
        }
        menu.addItem(withTitle: "Reopen Closed Tab", action: #selector(ExplorerApp.reopenTab(_:)), keyEquivalent: "").target = application
    }
    func menuDidClose(_ menu: NSMenu) { if menu === tabMenu { contextTab = nil } }
    @objc private func duplicateContext(_ sender: NSMenuItem) { application.duplicate(sender.representedObject as! ExplorerWindow) }
    @objc private func detachContext(_ sender: NSMenuItem) { application.detach((sender.representedObject as! ExplorerWindow).id) }
    @objc private func closeContext(_ sender: NSMenuItem) { (sender.representedObject as! ExplorerWindow).window!.performClose(sender) }
    @objc private func closeOthers(_ sender: NSMenuItem) { application.closeOtherTabs(sender.representedObject as! ExplorerWindow) }
    @objc private func closeLeft(_ sender: NSMenuItem) {
        let controller = sender.representedObject as! ExplorerWindow
        guard let index = windows.firstIndex(where: { $0 === controller.window }) else { return }
        let closing = Array(windows.prefix(index))
        guard application.confirmClosingTabs(closing.count) else { return }
        closing.forEach { $0.performClose(sender) }
        application.selectWindow(controller.window!)
    }
    @objc private func closeRight(_ sender: NSMenuItem) { application.closeOtherTabs(sender.representedObject as! ExplorerWindow, toRight: true) }
}
