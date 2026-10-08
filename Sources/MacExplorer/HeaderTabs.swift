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
final class HeaderTabs: NSView, NSMenuDelegate {
    private let scroll = NSScrollView()
    private let document = TabStrip()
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
    private var contentStart: NSLayoutConstraint!
    private var identityStart: NSLayoutConstraint!
    private let identity = NSStackView()
    var sidebarWidth: CGFloat = 210 {
        didSet {
            laidOutWidth = -1
            needsLayout = true
        }
    }
    private var application: ExplorerApp { NSApp.delegate as! ExplorerApp }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        document.setAccessibilityRole(.tabGroup)
        document.setAccessibilityLabel("Folder tabs")
        document.hover = { [weak self] point in self?.updateCloseButtons(at: point) }
        tabMenu.delegate = self
        scroll.documentView = document
        let logo = NSImageView()
        logo.image = NSApp.applicationIconImage
        logo.image?.isTemplate = false
        logo.imageScaling = .scaleProportionallyDown
        logo.setAccessibilityElement(false)
        logo.widthAnchor.constraint(equalToConstant: 20).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 20).isActive = true
        let name = NSTextField(labelWithString: "Mac Explorer")
        name.font = .systemFont(ofSize: 11, weight: .semibold)
        name.textColor = .secondaryLabelColor
        identity.addArrangedSubview(logo)
        identity.addArrangedSubview(name)
        identity.alignment = .centerY
        identity.spacing = 5
        add.bezelStyle = .accessoryBarAction
        add.borderShape = .circle
        add.showsBorderOnlyWhileMouseInside = true
        add.controlSize = .small
        add.setAccessibilityLabel("New tab")
        add.toolTip = "New tab — Command-T"
        allTabs.bezelStyle = .accessoryBarAction
        allTabs.borderShape = .circle
        allTabs.showsBorderOnlyWhileMouseInside = true
        allTabs.controlSize = .small
        allTabs.setAccessibilityLabel("All tabs")
        allTabs.toolTip = "Show all tabs in this window"
        allTabs.menu = NSMenu(title: "All Tabs")
        allTabs.menu!.delegate = self
        let allTabsLabel = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        allTabsLabel.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        allTabs.menu!.addItem(allTabsLabel)
        (allTabs.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        let actions = NSStackView(views: [allTabs, add])
        actions.alignment = .centerY
        actions.spacing = 4
        for button in [allTabs, add] {
            button.widthAnchor.constraint(equalToConstant: 30).isActive = true
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        }
        for child in [identity, scroll, actions] { child.translatesAutoresizingMaskIntoConstraints = false; addSubview(child) }
        contentStart = scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: sidebarWidth + 12)
        identityStart = identity.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 82)
        NSLayoutConstraint.activate([
            identityStart, identity.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            contentStart, scroll.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.heightAnchor.constraint(equalToConstant: 32),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), actions.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        insertion.wantsLayer = true
        insertion.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        insertion.isHidden = true
        addSubview(insertion)
        registerForDraggedTypes([.fileURL])
        // Title-bar chrome handles mouse events before accessory controls receive them.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown, event.keyCode == 53, self.drag != nil || self.pendingDrag != nil {
                self.cancelDrag()
                return nil
            }
            guard event.window === self.window else { return event }
            let documentPoint = self.document.convert(event.locationInWindow, from: nil)
            if self.drag == nil, self.pendingDrag == nil, event.type == .leftMouseDown {
                let controls: [NSButton] = self.closeButtons + [self.allTabs, self.add]
                if let button = controls.first(where: { !$0.isHidden && $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) }) {
                    button.mouseDown(with: event)
                    return nil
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
            guard self.scroll.bounds.contains(self.scroll.convert(event.locationInWindow, from: nil)),
                  let segment = self.segment(at: documentPoint) else { return event }
            switch event.type {
            case .leftMouseDown:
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

    override func layout() {
        if let window {
            // AppKit reserves the traffic-light area outside a top accessory's frame.
            let origin = convert(.zero, to: nil).x
            let width = window.frame.width - origin
            if abs(frame.width - width) > 0.5 { frame.size.width = width }
            identityStart.constant = max(0, 82 - origin)
            contentStart.constant = max(210, sidebarWidth) + 12 - origin
        }
        super.layout()
        if abs(bounds.width - laidOutWidth) > 0.5, !windows.isEmpty {
            arrangeTabs()
            document.scrollToVisible(tabFrames[windows.firstIndex(where: { $0 === selectedWindow })!])
        }
        allTabs.isHidden = document.frame.width <= scroll.contentSize.width
    }

    func update(windows: [NSWindow], selected: NSWindow) {
        if pendingDrag != nil { cancelDrag() }
        self.windows = windows
        selectedWindow = selected
        tabButtons.forEach { $0.removeFromSuperview() }
        closeButtons.forEach { $0.removeFromSuperview() }
        tabButtons = []
        closeButtons = []
        tabFrames = []
        let font = NSFont.systemFont(ofSize: 12)
        for (index, window) in windows.enumerated() {
            let button = NSButton(frame: .zero)
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .accessoryBar
            button.isBordered = true
            button.showsBorderOnlyWhileMouseInside = window !== selected
            button.borderShape = .capsule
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
            let icon = NSImage(systemSymbolName: folder == nil ? "house" : "folder", accessibilityDescription: nil)!
            icon.size = NSSize(width: 14, height: 14)
            button.image = icon
            let path = application.controllers.first(where: { $0.window === window })?.history.current?.path ?? "Home"
            button.toolTip = path + "\nDrag to reorder or move to another window"
            button.setAccessibilityLabel(window.title)
            document.addSubview(button)
            tabButtons.append(button)
            if windows.count > 1 {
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
        document.scrollToVisible(tabFrames[windows.firstIndex(where: { $0 === selected })!])
    }

    private func arrangeTabs() {
        laidOutWidth = bounds.width
        let available = max(0, scroll.contentSize.width)
        let maximum = max(100, min(220, (available - CGFloat(windows.count - 1) * 6) / CGFloat(windows.count)))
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
            x = rect.maxX + 6
        }
        for button in closeButtons {
            let rect = tabFrames[button.tag]
            button.frame = NSRect(x: rect.maxX - 30, y: rect.midY - 12, width: 24, height: 24)
        }
        document.frame = NSRect(x: 0, y: 0, width: max(0, x - 6), height: 32)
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

    private func segment(at point: NSPoint) -> Int? { tabFrames.firstIndex { $0.contains(point) } }
    @objc private func selectTab(_ sender: NSButton) { application.selectWindow(windows[sender.tag]) }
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
    private func fileDropTarget(_ info: any NSDraggingInfo) -> ExplorerWindow? {
        guard let segment = segment(at: document.convert(info.draggingLocation, from: nil)), scroll.bounds.contains(scroll.convert(info.draggingLocation, from: nil)) else { return nil }
        return application.controllers.first { $0.window === windows[segment] && $0.history.current != nil }
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        scrollDuringDrag(at: sender.draggingLocation)
        guard let target = fileDropTarget(sender), !application.isOperating else { fileHover?.cancel(); fileTarget = nil; return [] }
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
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { fileHover?.cancel(); fileTarget = nil }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { fileDropTarget(sender) != nil }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        fileHover?.cancel()
        fileTarget = nil
        guard let target = fileDropTarget(sender), let folder = target.history.current,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
        return application.dropFiles(urls, into: target, folder: folder, modifiers: NSEvent.modifierFlags, sourceMask: sender.draggingSourceOperationMask)
    }
    private func beginDrag(_ segment: Int, start: NSPoint) {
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
        if let target = dropWindow(at: point) {
            let location = target.window!.convertPoint(fromScreen: point)
            target.headerTabs.scrollDuringDrag(at: location)
            target.headerTabs.showInsertion(at: location, excluding: drag.id)
        }
    }
    private func finishDrag(at point: NSPoint) {
        let id = drag!.id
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
            for window in windows {
                let controller = application.controllers.first { $0.window === window }!
                let path = controller.history.current
                let title = path.map { "\(window.title) — \($0.deletingLastPathComponent().path)" } ?? window.title
                let item = menu.addItem(withTitle: title, action: #selector(selectListedTab(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = window
                item.state = window === selectedWindow ? .on : .off
                item.toolTip = path?.path ?? "Home"
            }
            return
        }
        if contextTab == nil { contextTab = application.controllers.first { $0.window === selectedWindow } }
        menu.removeAllItems()
        for (title, action) in [("Duplicate Tab", #selector(duplicateContext(_:))), ("Move Tab to New Window", #selector(detachContext(_:))),
            ("Close Tab", #selector(closeContext(_:))), ("Close Other Tabs", #selector(closeOthers(_:))), ("Close Tabs to the Right", #selector(closeRight(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = contextTab
        }
    }
    func menuDidClose(_ menu: NSMenu) { if menu === tabMenu { contextTab = nil } }
    @objc private func duplicateContext(_ sender: NSMenuItem) { application.duplicate(sender.representedObject as! ExplorerWindow) }
    @objc private func detachContext(_ sender: NSMenuItem) { application.detach((sender.representedObject as! ExplorerWindow).id) }
    @objc private func closeContext(_ sender: NSMenuItem) { (sender.representedObject as! ExplorerWindow).window!.performClose(sender) }
    @objc private func closeOthers(_ sender: NSMenuItem) { application.closeOtherTabs(sender.representedObject as! ExplorerWindow) }
    @objc private func closeRight(_ sender: NSMenuItem) { application.closeOtherTabs(sender.representedObject as! ExplorerWindow, toRight: true) }
}
