import AppKit
import ExplorerCore
import UniformTypeIdentifiers

extension FileTag {
    @MainActor var image: NSImage {
        let colors: [NSColor] = [.secondaryLabelColor, .systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange]
        return NSImage(systemSymbolName: "tag.fill", accessibilityDescription: name)!.withSymbolConfiguration(.init(paletteColors: [colors[min(max(color, 0), 7)]]))!
    }
}

@MainActor
extension ExplorerWindow {
    func newItemsMenu() -> NSMenu {
        let menu = NSMenu(title: "New")
        menu.addItem(withTitle: "Folder…", action: #selector(newFolder(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for template in FileTemplate.allCases {
            let item = menu.addItem(withTitle: template.rawValue, action: #selector(newFile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = template
            item.image = NSWorkspace.shared.icon(for: UTType(filenameExtension: URL(fileURLWithPath: template.filename).pathExtension) ?? .data)
            item.image?.size = NSSize(width: 16, height: 16)
        }
        return menu
    }

    func fileContextMenu(origin: FileBrowser) -> NSMenu {
        guard !isClosed, let window, window.windowController === self,
              origin.view.window === window, !origin.isSuspended, !origin.showingHome else { return NSMenu() }
        let secondary: Bool
        if origin === browser || origin.view.isDescendant(of: browser.view) {
            guard case .folder = history.location,
                  !browser.isSuspended, !browser.showingHome else { return NSMenu() }
            secondary = false
        } else if let pane = companion,
                  origin === pane.browser || origin.view.isDescendant(of: pane.browser.view) {
            guard pane.canEditDetailsColumns, case .folder = pane.route,
                  !pane.browser.isSuspended, !pane.browser.showingHome else { return NSMenu() }
            secondary = true
        } else { return NSMenu() }
        // Context preparation has already established the pane's final cached selection.
        secondaryIsActive = secondary
        validateCommands()
        return fileContextMenu()
    }

    func fileContextMenu() -> NSMenu {
        let menu = NSMenu()
        guard fileCommandsAllowed else { return menu }
        let selected = commandSelection
        if !selected.isEmpty {
            menu.addItem(withTitle: "Open", action: #selector(openSelection(_:)), keyEquivalent: "")
            let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            openWith.submenu = openWithMenu()
            menu.addItem(openWith)
            menu.addItem(withTitle: "Quick Look", action: #selector(quickLook(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Get Info", action: #selector(showProperties(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Share…", action: #selector(shareItems(_:)), keyEquivalent: "")
            let tags = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "")
            tags.submenu = tagsMenu()
            menu.addItem(tags)
            menu.addItem(.separator())
            for (title, action) in [("Cut", #selector(cut(_:))), ("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:))), ("Rename…", #selector(renameItem(_:))), ("Duplicate", #selector(duplicateItems(_:))), ("Move to Trash…", #selector(trashItems(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            }
            menu.addItem(withTitle: "Compress to ZIP", action: #selector(compressItems(_:)), keyEquivalent: "")
            if selected.count == 1, selected[0].url.pathExtension.lowercased() == "zip", !selected[0].isDirectory {
                menu.addItem(withTitle: "Extract ZIP to New Folder", action: #selector(extractArchive(_:)), keyEquivalent: "")
            }
            if selected.count == 1, selected[0].canBrowse {
                menu.addItem(withTitle: "Open Folder in New Tab", action: #selector(openFolderTab(_:)), keyEquivalent: "")
                menu.addItem(withTitle: "Open Folder in Other Pane", action: #selector(openFolderInPane(_:)), keyEquivalent: "")
                menu.addItem(withTitle: "Add to Favorites", action: #selector(pinSelection(_:)), keyEquivalent: "")
            }
            menu.addItem(withTitle: "Copy Path", action: #selector(copyPath(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Show in Finder", action: #selector(revealInFinder(_:)), keyEquivalent: "")
        } else {
            let new = NSMenuItem(title: "New", action: nil, keyEquivalent: "")
            new.submenu = newItemsMenu()
            menu.addItem(new)
            menu.addItem(withTitle: "Paste", action: #selector(paste(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Refresh", action: #selector(refresh(_:)), keyEquivalent: "")
        }
        menu.addItem(.separator())
        let terminal = NSMenuItem(title: "Open in Terminal", action: nil, keyEquivalent: "")
        terminal.submenu = terminalMenu()
        menu.addItem(terminal)
        for item in menu.items where item.action != nil { item.target = self }
        return menu
    }

    @objc func openFolderTab(_ sender: Any?) { guard fileCommandsAllowed else { return }; if let folder = commandSelection.first, folder.canBrowse { application.openLocation(folder.url, tab: true) } }
    @objc func pinSelection(_ sender: Any?) { guard fileCommandsAllowed else { return }; application.insertFavorites(commandSelection.filter(\.canBrowse).map(\.url)) }

    func openWithMenu() -> NSMenu {
        let menu = NSMenu(title: "Open With")
        let urls = commandSelection.map(\.url)
        if let first = urls.first {
            let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: first)
            let choices = NSWorkspace.shared.urlsForApplications(toOpen: first).filter { app in urls.dropFirst().allSatisfy { NSWorkspace.shared.urlsForApplications(toOpen: $0).contains(app) } }
            for app in choices {
                let title = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "") + (app == defaultApp ? " (default)" : "")
                let item = menu.addItem(withTitle: title, action: #selector(openInApplication(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = app
                item.image = NSWorkspace.shared.icon(forFile: app.path)
                item.image?.size = NSSize(width: 16, height: 16)
            }
            if !choices.isEmpty { menu.addItem(.separator()) }
        }
        menu.addItem(withTitle: "Other Application…", action: #selector(openWith(_:)), keyEquivalent: "").target = self
        return menu
    }
    @objc func openInApplication(_ sender: NSMenuItem) { guard fileCommandsAllowed else { return }; launchFiles(commandSelection.map(\.url), application: sender.representedObject as! URL, identity: commandIdentity) }
    private func launchFiles(_ urls: [URL], application: URL, identity: UUID) {
        guard isCurrentCommand(identity), !urls.isEmpty else { return }
        let originalWindow = window
        let errorSheet = fileApplicationErrorSheet
        let errorAppModal = fileApplicationErrorAppModal
        fileApplicationOpen(urls, application) { [weak self] error in
            if let error {
                ExplorerWindow.routeFileApplicationError(error, owner: self, capturedWindow: originalWindow,
                    sheet: errorSheet, appModal: errorAppModal)
            }
            else { for url in urls { self?.application.recordRecent(url) } }
        }
    }
    @objc func openWith(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let entries = commandSelection
        let identity = commandIdentity
        guard !entries.isEmpty else { return }
        let always = NSButton(checkboxWithTitle: "Always use this application for \(entries[0].kind) files", target: nil, action: nil)
        always.isEnabled = !entries[0].isDirectory && entries.allSatisfy { $0.typeIdentifier == entries[0].typeIdentifier }
        let originalWindow = window
        let errorSheet = fileApplicationErrorSheet
        let errorAppModal = fileApplicationErrorAppModal
        fileApplicationPicker(always, window!) { [weak self] response, selectedApplication in
            guard response == .OK, let app = selectedApplication, let self, self.isCurrentCommand(identity) else { return }
            let urls = entries.map(\.url)
            if always.state == .on {
                self.fileApplicationSetDefault(app, urls[0]) { error in
                    if let error {
                        ExplorerWindow.routeFileApplicationError(error, owner: self, capturedWindow: originalWindow,
                            sheet: errorSheet, appModal: errorAppModal)
                    } else { self.launchFiles(urls, application: app, identity: identity) }
                }
            } else { self.launchFiles(urls, application: app, identity: identity) }
        }
    }

    func terminalMenu() -> NSMenu {
        let menu = NSMenu(title: "Open in Terminal")
        menu.addItem(withTitle: "Open in \(application.terminalName)", action: #selector(openTerminal(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for url in application.terminalApps {
            let title = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            let item = menu.addItem(withTitle: title, action: #selector(openInTerminalApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.image = NSWorkspace.shared.icon(forFile: url.path)
            item.image?.size = NSSize(width: 16, height: 16)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Choose Another Terminal…", action: #selector(ExplorerApp.chooseTerminal(_:)), keyEquivalent: "").target = application
        menu.addItem(withTitle: "Set Preferred Terminal…", action: #selector(ExplorerApp.showSettings(_:)), keyEquivalent: "").target = application
        return menu
    }
    @objc func openInTerminalApp(_ sender: NSMenuItem) { guard fileCommandsAllowed else { return }; openTerminalApplication(sender.representedObject as! URL) }
    func openTerminalApplication(_ app: URL) {
        guard fileCommandsAllowed else { return }
        let entry = commandSelection.count == 1 ? commandSelection[0] : nil
        guard let folder = entry.map({ $0.canBrowse ? $0.url : $0.url.deletingLastPathComponent() }) ?? commandLocation else { return }
        let originalWindow = window
        let errorSheet = fileApplicationErrorSheet
        let errorAppModal = fileApplicationErrorAppModal
        fileApplicationOpen([folder], app) { [weak self] error in
            if let error {
                ExplorerWindow.routeFileApplicationError(error, owner: self, capturedWindow: originalWindow,
                    sheet: errorSheet, appModal: errorAppModal)
            }
        }
    }

    func tagsMenu() -> NSMenu {
        let menu = NSMenu(title: "Tags")
        for tag in application.knownTags {
            let item = menu.addItem(withTitle: tag.name, action: #selector(toggleTag(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tag
            item.image = tag.image
            let counts = commandSelection.filter { $0.tags.contains(where: { $0.name == tag.name }) }.count
            item.state = counts == commandSelection.count ? .on : counts > 0 ? .mixed : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Edit Tags…", action: #selector(editTags(_:)), keyEquivalent: "").target = self
        return menu
    }
    @objc func toggleTag(_ sender: NSMenuItem) {
        guard let origin = captureTagEditOrigin(), let tag = sender.representedObject as? FileTag else { return }
        prepareTags(origin: origin) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let session):
                if !self.applyTags(session, changes: session.toggling(tag), origin: origin), origin.isCurrent() {
                    self.presentTagError(NSError(domain: "Tags", code: 1, userInfo: [NSLocalizedDescriptionKey:
                        "Another operation is running. Edit tags again when it finishes."]))
                }
            case .failure(let error): self.presentTagError(error)
            }
        }
    }
    @objc func editTags(_ sender: Any?) {
        guard let origin = captureTagEditOrigin() else { return }
        editTags(origin: origin)
    }
    func editTags(origin: TagEditOrigin) {
        guard origin.isCurrent() else { return }
        prepareTags(origin: origin) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error): self.presentTagError(error)
            case .success(let session):
                self.presentTagDraft(session, origin: origin, tokens: session.commonTags.map(\.name))
            }
        }
    }
    private func presentTagDraft(_ session: TagEditSession, origin: TagEditOrigin,
                                 tokens: [String], busy: Bool = false) {
        guard origin.isCurrent() else { return }
        let alert = NSAlert()
        alert.messageText = session.snapshots.count == 1 ? "Tags for \(origin.targetURLs[0].lastPathComponent)" : "Tags for \(session.snapshots.count) items"
        alert.informativeText = busy
            ? "Another operation is running. Your entered tags are retained. Choose Save Tags when it finishes."
            : "Enter tags separated by commas. Tags shared by all selected items are shown; other existing tags are preserved."
        alert.addButton(withTitle: "Save Tags")
        alert.addButton(withTitle: "Cancel")
        let field = NSTokenField(frame: NSRect(x: 0, y: 0, width: 380, height: 26))
        field.objectValue = tokens
        field.tokenizingCharacterSet = CharacterSet(charactersIn: ",")
        field.setAccessibilityLabel("File tags")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        presentTagEditor(alert, origin: origin) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, origin.isCurrent() else { return }
            field.validateEditing()
            let entered = field.objectValue as? [String] ?? []
            let changes = session.replacingCommonTags(entered, knownTags: self.application.knownTags)
            if !self.applyTags(session, changes: changes, origin: origin), origin.isCurrent() {
                self.presentTagDraft(session, origin: origin, tokens: entered, busy: true)
            }
        }
    }
    private func applyTags(_ session: TagEditSession, changes: [TagChange], origin: TagEditOrigin) -> Bool {
        guard origin.isCurrent() else { return false }
        return application.applyTagEdit(session, changes: changes) { [weak self] message in
            self?.deliverTagOutcome(message, origin: origin)
        }
    }
    @objc func filterTag(_ sender: NSMenuItem) { guard fileCommandsAllowed else { return }; sidebar.filterTag?(sender.representedObject as? String) }
}
