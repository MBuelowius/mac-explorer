// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
class BaseLayoutPage: NSView, IBaseLayoutPage, NSTextFieldDelegate {
    final class LayoutScrollView: NSScrollView {
        override func scrollWheel(with event: NSEvent) {
            let general = Ioc.default.getRequiredService(IGeneralSettingsService.self)
            if !general.enableSmoothScrolling, !event.momentumPhase.intersection([.began, .changed]).isEmpty {
                return
            }
            super.scrollWheel(with: event)
        }
    }

    private weak var shell: BaseShellPage?
    var associatedInstance: BaseShellPage? { shell }
    let commandsViewModel: BaseLayoutViewModel
    let folderViewSettings: FolderViewSettings
    let scrollView = LayoutScrollView()
    private let appearanceSettings = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private let emptyIndicator = FolderEmptyIndicator(labelWithString: "")
    private let unavailableIndicator = LocationUnavailableIndicator()
    private let progress = NSProgressIndicator()
    private var changes: Set<AnyCancellable> = []
    private var checkboxSettingsChanges: AnyCancellable?
    private var hoverSelection: DispatchWorkItem?
    private var editing: (field: NSTextField, label: NSTextField, url: URL, hiddenExtension: String, isFolder: Bool)?
    private(set) var isDraggingSelection = false

    init(_ arguments: BaseShellPage.NavigationArguments) {
        let shell = arguments.associatedTabInstance
        self.shell = shell
        commandsViewModel = BaseLayoutViewModel(associatedInstance: shell)
        folderViewSettings = FolderViewSettings(settings: commandsViewModel.layoutSettings, path: shell.activeFolderPath)
        super.init(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        fill(with: scrollView)
        appearanceSettings.propertyChanged.sink { [weak self] key in
            guard let self else { return }
            if key == "AppThemeFontFamily" { reloadItems() }
        }.store(in: &changes)
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        for indicator in [emptyIndicator, unavailableIndicator, progress] {
            addSubview(indicator)
            indicator.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                indicator.topAnchor.constraint(equalTo: topAnchor, constant: 125),
                indicator.centerXAnchor.constraint(equalTo: centerXAnchor),
                indicator.widthAnchor.constraint(lessThanOrEqualToConstant: 400),
                indicator.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -24)
            ])
        }
        shell.shellViewModel.propertyChanged.sink { [weak self, weak shell] key in
            guard let self, let shell else { return }
            switch key {
            case "listedItems":
                endRename(commit: false)
                reloadItems()
                updateIndicators()
            case "selectedItems":
                if editing != nil, shell.shellViewModel.selectedItems.count != 1 ||
                    editing?.url.path != shell.shellViewModel.selectedItems.first?.itemPath {
                    endRename(commit: true)
                }
                updateSelection()
            case "isLoading":
                updateIndicators()
            default:
                break
            }
        }.store(in: &changes)
        checkboxSettingsChanges = commandsViewModel.folders.propertyChanged.sink { [weak self] key in
            if key == "ShowCheckboxesWhenSelectingItems" { self?.refreshSelectionCheckboxes() }
        }
        updateIndicators()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    var isRenamingItem: Bool { shell?.isRenamingItem == true }
    var selectedItems: [ListedItem] { shell?.selectedItems ?? [] }

    func fileFont(_ baseFont: NSFont) -> NSFont {
        NSFontManager.shared.font(
            withFamily: appearanceSettings.appThemeFontFamily,
            traits: NSFontManager.shared.traits(of: baseFont),
            weight: NSFontManager.shared.weight(of: baseFont),
            size: baseFont.pointSize
        ) ?? baseFont
    }

    func itemEntered(_ item: ListedItem, modifiers: NSEvent.ModifierFlags) {
        itemExited()
        guard commandsViewModel.folders.selectFilesOnHover else { return }
        let work = DispatchWorkItem { [weak self, weak item] in
            guard let self, let item, let shell, window?.isKeyWindow == true, !isRenamingItem, !isDraggingSelection,
                  commandsViewModel.folders.selectFilesOnHover,
                  let target = shell.listedItems.firstIndex(where: { $0 === item }) else { return }
            if modifiers == .command {
                if !selectedItems.contains(where: { $0 === item }) {
                    commandsViewModel.setSelection(selectedItems + [item])
                }
            } else if modifiers == .shift, let last = selectedItems.last,
                      let anchor = shell.listedItems.firstIndex(where: { $0 === last }) {
                let range = min(anchor, target)...max(anchor, target)
                commandsViewModel.setSelection(selectedItems + Array(shell.listedItems[range]))
            } else if selectedItems.count <= 1 {
                commandsViewModel.setSelection([item])
            }
        }
        hoverSelection = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func itemExited() {
        hoverSelection?.cancel()
        hoverSelection = nil
    }

    func focusItems() {
        if let document = scrollView.documentView { window?.makeFirstResponder(document) }
    }

    func reloadItems() {}
    func updateSelection() {}
    func refreshSelectionCheckboxes() {}
    func startRename() {}

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu(for: nil, event: event) }

    func trackSelection(from event: NSEvent, in view: NSView, intersects: (NSRect) -> Set<String>) {
        guard editing == nil else { return }
        let paths = Set(selectedItems.compactMap(\.itemPath))
        var didDrag = false
        defer { isDraggingSelection = false }
        RectangleSelection.track(from: event, in: view, selectedPaths: paths, intersects: intersects) { paths, dragging in
            didDrag = didDrag || dragging
            isDraggingSelection = didDrag
            associatedInstance?.shellViewModel.setSelection(paths)
        }
        if !didDrag, event.clickCount == 2, commandsViewModel.folders.doubleClickToGoUp,
           event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty {
            associatedInstance?.upClick()
        }
    }

    // macOS: WinUI inline TextBox and F2 -> an AppKit field editor on Return.
    func beginRename(_ item: ListedItem, replacing label: NSTextField) {
        guard editing == nil, let path = item.itemPath, let window, let shell = associatedInstance,
              ![.recycleBin, .zipFolder, .ftp].contains(shell.pageType) else { return }
        let url = URL(fileURLWithPath: path)
        let hiddenExtension = !item.isFolder && !commandsViewModel.folders.showFileExtensions ? url.pathExtension : ""
        let original = url.lastPathComponent
        let stem = (original as NSString).deletingPathExtension
        let name = !hiddenExtension.isEmpty && !stem.isEmpty ? stem : original
        let field = NSTextField(string: name)
        field.font = label.font
        field.alignment = label.alignment
        field.usesSingleLineMode = true
        field.delegate = self
        let rect = convert(label.bounds, from: label).insetBy(dx: -2, dy: -3)
        field.frame = rect
        addSubview(field, positioned: .above, relativeTo: nil)
        label.isHidden = true
        editing = (field, label, url, hiddenExtension, item.isFolder)
        shell.isRenamingItem = true
        guard window.makeFirstResponder(field) else { endRename(commit: false); return }
        if let editor = field.currentEditor() {
            let length = item.isFolder || stem.isEmpty || !hiddenExtension.isEmpty ? name.utf16.count : stem.utf16.count
            editor.selectedRange = NSRange(location: 0, length: length)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === editing?.field else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endRename(commit: false)
        } else if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            endRename(commit: true)
        } else {
            return false
        }
        focusItems()
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as? NSTextField === editing?.field { endRename(commit: true) }
    }

    func endRename(commit: Bool) {
        guard let editing else { return }
        self.editing = nil
        let name = (editing.field.currentEditor()?.string ?? editing.field.stringValue)
        editing.field.delegate = nil
        editing.field.removeFromSuperview()
        editing.label.isHidden = false
        associatedInstance?.isRenamingItem = false
        guard commit, let shell = associatedInstance else { return }
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError, userInfo: [
                NSLocalizedDescriptionKey: "RenameErrorNameInvalidText".getLocalizedResource()
            ])
            shell.presentError(error)
            return
        }
        let finalName = editing.hiddenExtension.isEmpty ? name : "\(name).\(editing.hiddenExtension)"
        guard finalName != editing.url.lastPathComponent else { return }
        let destination = editing.url.deletingLastPathComponent().appendingPathComponent(finalName)
        let source = editing.url
        let location = shell.shellViewModel.location
        let warns = !editing.isFolder && commandsViewModel.folders.showFileExtensionWarning &&
            source.pathExtension.caseInsensitiveCompare(destination.pathExtension) != .orderedSame
        Task { [weak shell] in
            if warns {
                guard await DialogDisplayHelper.showDialogAsync(
                    "Rename".getLocalizedResource(), "RenameFileDialogText".getLocalizedResource(),
                    primaryText: "Yes".getLocalizedResource(), secondaryText: "No".getLocalizedResource()) else { return }
            }
            do {
                try await FilesystemOperations.renameAsync(source.path, destination.lastPathComponent)
                Ioc.default.getService(StorageHistoryWrapper.self)?.record(.rename,
                    source: [StorageHelpers.fromPathAndType(source.path, editing.isFolder ? .directory : .file)],
                    destination: [StorageHelpers.fromPathAndType(destination.path, editing.isFolder ? .directory : .file)])
                guard let shell, shell.shellViewModel.location == location else { return }
                await shell.refreshClick()
                await shell.selectItem(destination.path)
            } catch { shell?.presentError(error) }
        }
    }

    // macOS: Windows DataPackage and drag callbacks -> file URLs exchanged by an AppKit dragging session.
    static func pasteboardWriter(for item: ListedItem?) -> (any NSPasteboardWriting)? {
        guard let item, item.archiveEntry == nil, let path = item.itemPath, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path) as NSURL
    }

    func dropFolder(_ item: ListedItem) -> URL? {
        guard item.isFolder, !item.isPackage, let path = (item as? any IShortcutItem)?.targetPath ?? item.itemPath else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func dropTarget(_ folder: URL?) -> URL? {
        guard let shell = associatedInstance, [.folder, .cloudDrive].contains(shell.pageType), shell.folder != nil else { return nil }
        return folder ?? shell.workingDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func dropSources(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    func dropOperation(_ info: any NSDraggingInfo, into folder: URL?) -> NSDragOperation {
        guard let destination = dropTarget(folder), FileManager.default.isWritableFile(atPath: destination.path) else { return [] }
        let sources = dropSources(info)
        guard !sources.isEmpty else { return [] }
        let resolved = destination.resolvingSymlinksInPath().standardizedFileURL
        guard sources.allSatisfy({ source in
            let source = source.resolvingSymlinksInPath().standardizedFileURL
            return resolved.path != source.path && !resolved.path.hasPrefix(source.path == "/" ? "/" : source.path + "/")
        }) else { return [] }
        let mask = info.draggingSourceOperationMask
        let sameParent = sources.contains { $0.deletingLastPathComponent().resolvingSymlinksInPath().path == resolved.path }
        guard !sameParent else { return [] }
        let volume = try? resolved.resourceValues(forKeys: [.volumeURLKey]).volume
        let sameVolume = volume != nil && sources.allSatisfy { (try? $0.resourceValues(forKeys: [.volumeURLKey]).volume) == volume }
        if sameVolume && mask.contains(.move) && !NSEvent.modifierFlags.contains(.option) { return .move }
        if mask.contains(.copy) { return .copy }
        return mask.contains(.move) ? .move : []
    }

    func acceptDrop(_ info: any NSDraggingInfo, into folder: URL?) -> Bool {
        let operation = dropOperation(info, into: folder)
        guard !operation.isEmpty, let target = dropTarget(folder), associatedInstance != nil else { return false }
        let sources = dropSources(info)
        if info.draggingPasteboard.availableType(from: [ShelfPane.shelfBinderType]) != nil {
            // Items dragged from the shelf ask what to do, as upstream's Files_ShelfBinder drop flyout.
            let point = convert(info.draggingLocation, from: nil)
            DispatchQueue.main.async { [weak self] in self?.showShelfDropMenu(sources, into: target, at: point) }
            return true
        }
        performDrop(operation == .move ? 1 : 0, sources: sources, into: target)
        return true
    }

    private func showShelfDropMenu(_ sources: [URL], into target: URL, at point: NSPoint) {
        let menu = NSMenu()
        let folderName = target.path == "/" ? "/" : target.lastPathComponent
        for (tag, resource) in ["CopyToFolderCaptionText", "MoveToFolderCaptionText", "LinkToFolderCaptionText"].enumerated() {
            let item = menu.addItem(withTitle: resource.getLocalizedFormatResource(folderName),
                                    action: #selector(shelfDropMenuItem(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            item.representedObject = (sources, target)
        }
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func shelfDropMenuItem(_ item: NSMenuItem) {
        guard let (sources, target) = item.representedObject as? ([URL], URL) else { return }
        performDrop(item.tag, sources: sources, into: target)
    }

    // 0 copies, 1 moves, 2 creates links.
    private func performDrop(_ operation: Int, sources: [URL], into target: URL) {
        guard let shell = associatedInstance else { return }
        let location = shell.shellViewModel.location
        let targets = sources.map { target.appendingPathComponent($0.lastPathComponent).path }
        // Dropped items go through FilesystemHelpers so they show in the Status Center like a paste.
        let helpers = Ioc.default.getRequiredService(IFilesystemHelpers.self)
        Task { [weak shell] in
            var failure: (any Error)?
            do {
                switch operation {
                case 1: try await helpers.moveItemsAsync(sources.map(\.path), targets, showDialog: false, recordHistory: true)
                case 2: try await FilesystemOperations.createLinksAsync(sources.map(\.path), targets)
                default: try await helpers.copyItemsAsync(sources.map(\.path), targets, showDialog: false)
                }
            } catch { failure = error }
            guard let shell else { return }
            if shell.shellViewModel.location == location { await shell.refreshClick() }
            if let error = failure as NSError? { shell.presentError(error) }
        }
    }

    func contextMenu(for item: ListedItem?, event: NSEvent) -> NSMenu? {
        guard let shell = associatedInstance else { return nil }
        shell.owner?.activate(shell)
        if let item {
            if !selectedItems.contains(where: { $0.itemPath == item.itemPath }) { commandsViewModel.setSelection([item]) }
        } else {
            shell.clearSelection()
        }
        let models = ContentPageContextFlyoutFactory.items(for: shell, hasSelection: item != nil, extended: event.modifierFlags.contains(.shift))
        let menu = ContextFlyoutModelToElementHelper.menu(models, target: self)
        return menu.numberOfItems == 0 ? nil : menu
    }

    @objc func executeMenuCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? any IRichCommand, let shell = associatedInstance else { return }
        App.execute(command, in: shell.window) { [weak shell] in
            if let shell { shell.owner?.activate(shell) }
            return {}
        }
    }

    private func updateIndicators() {
        guard let model = shell?.shellViewModel else { return }
        let empty = model.listedItems.isEmpty
        let loading = empty && model.isLoading
        if loading { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
        unavailableIndicator.isHidden = model.loadError == nil || loading
        if let error = model.loadError { unavailableIndicator.update(error) }
        emptyIndicator.isHidden = !empty || loading || !unavailableIndicator.isHidden
        emptyIndicator.update(isSearch: model.location.query != nil || !model.filesAndFoldersFilter.isEmpty)
    }
}

// macOS: the selection is offered to the Services menus (app menu and context menu) as file URLs.
extension BaseLayoutPage: @MainActor NSServicesMenuRequestor {
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType == .fileURL, returnType == nil, shell?.pageType != .zipFolder, !selectedItems.isEmpty { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard shell?.pageType != .zipFolder else { return false }
        let urls = selectedItems.compactMap(\.itemPath).map { URL(fileURLWithPath: $0) as NSURL }
        guard !urls.isEmpty else { return false }
        pboard.clearContents()
        return pboard.writeObjects(urls)
    }
}
