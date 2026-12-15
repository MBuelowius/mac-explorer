// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesShared

// macOS: upstream registers one view model in Ioc and reads IContentPageContext, which follows the key window only;
// each window's MainPage owns one bound to its active pane, so a background window keeps showing its own selection.
@MainActor
final class InfoPaneViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()

    private let infoPaneSettingsService = Ioc.default.getRequiredService(IInfoPaneSettingsService.self)
    private let drivesViewModel = Ioc.default.getService(DrivesViewModel.self)

    private weak var shellPage: (any IShellPage)?
    private var pageChanges: Set<AnyCancellable> = []
    private var settingsChanges: AnyCancellable?
    private var selectionTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?

    // Value indicating if the info pane is on/off
    var isEnabled: Bool { infoPaneSettingsService.isInfoPaneEnabled }

    // Current selected item in the file list.
    private(set) var selectedItem: ListedItem? {
        didSet {
            guard selectedItem !== oldValue else { return }
            setDriveItem()
            propertyChanged.send("selectedItem")
        }
    }

    // Current selected drive if any.
    private(set) var selectedDriveItem: DriveItem?

    // Enum indicating whether to show the details or preview tab
    var selectedTab: InfoPaneTabs {
        get { infoPaneSettingsService.selectedTab }
        set { if newValue != infoPaneSettingsService.selectedTab { infoPaneSettingsService.selectedTab = newValue } }
    }

    // Enum indicating if details/preview are available
    private(set) var previewPaneState = PreviewPaneStates.noItemSelected {
        didSet { if previewPaneState != oldValue { propertyChanged.send("previewPaneState") } }
    }

    // Value indicating if the download cloud files option should be displayed
    private(set) var showCloudItemButton = false

    private(set) var previewPaneContent: NSView? {
        didSet {
            guard previewPaneContent !== oldValue else { return }
            // Release the native preview hosts before their view goes.
            (oldValue as? ShellPreview)?.unloadPreview()
            (oldValue as? MediaPreview)?.unloadPreview()
            propertyChanged.send("previewPaneContent")
        }
    }

    // macOS: upstream reads MainPage.ViewModel.ShouldPreviewPaneBeActive through the window's frame; MainPage sets it here.
    var shouldPreviewPaneBeActive = false {
        didSet {
            guard shouldPreviewPaneBeActive != oldValue else { return }
            if shouldPreviewPaneBeActive { updateSelectedItemPreviewAsync() } else { unloadPreview() }
        }
    }

    init() {
        settingsChanges = infoPaneSettingsService.propertyChanged.sink { [weak self] key in
            self?.previewSettingsServiceOnPropertyChangedEvent(key)
        }
    }

    func bind(_ page: (any IShellPage)?) {
        guard page !== shellPage else { return }
        shellPage = page
        pageChanges.removeAll()
        page?.propertyChanged
            .filter { $0 == "selectedItems" || $0 == "folder" }
            .sink { [weak self] _ in self?.contentPageContextPropertyChanged() }
            .store(in: &pageChanges)
        page?.contentChanged.sink { [weak self] in self?.contentPageContextPropertyChanged() }.store(in: &pageChanges)
        contentPageContextPropertyChanged()
    }

    private var contextSelectedItem: ListedItem? {
        guard let items = shellPage?.selectedItems, items.count == 1 else { return nil }
        return items.first
    }

    private func contentPageContextPropertyChanged() {
        // Don't update preview pane when the selected item changes too frequently
        let tempSelectedItem = contextSelectedItem
        let tempFolder = shellPage?.folder
        selectionTask?.cancel()
        selectionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            // Skip if the selection changed while waiting (e.g. right-click clears then adds the item)
            guard let self, !Task.isCancelled, tempSelectedItem === contextSelectedItem, tempFolder === shellPage?.folder else { return }
            selectedItem = tempSelectedItem
            if shouldPreviewPaneBeActive { updateSelectedItemPreviewAsync() }
        }
    }

    private func loadPreviewControlAsync(_ downloadItem: Bool) async throws {
        guard let item = selectedItem else { throw CocoaError(.fileNoSuchFile) }

        if item.isHiddenItem && !item.isDriveRoot {
            previewPaneState = .noPreviewOrDetailsAvailable
            previewPaneContent = nil
            return
        }

        var control = try await getBuiltInPreviewControlAsync(item, downloadItem)
        try Task.checkCancellation()

        if control == nil {
            let basicModel = BasicPreviewViewModel(item)
            try await basicModel.loadAsync()
            try Task.checkCancellation()
            control = BasicPreview(basicModel)
        }

        previewPaneContent = control
        previewPaneState = selectedDriveItem != nil ? .driveStorageDetailsAvailable : .previewAndDetailsAvailable
    }

    private func getBuiltInPreviewControlAsync(_ item: ListedItem, _ downloadItem: Bool) async throws -> NSView? {
        showCloudItemButton = false

        if item.isRecycleBinItem {
            if item.isFolder && !item.isArchive {
                let model = FolderPreviewViewModel(item, infoPaneViewModel: self)
                try await model.loadAsync()
                return FolderPreview(model)
            }
            let model = BasicPreviewViewModel(item)
            try await model.loadAsync()
            return BasicPreview(model)
        }

        if item.isShortcut {
            let model = ShortcutPreviewViewModel(item)
            try await model.loadAsync()
            return BasicPreview(model)
        }

        var archiveExtension: String?
        if FileExtensionHelpers.isBrowsableZipFile(item.itemPath, ext: &archiveExtension) {
            let model = ArchivePreviewViewModel(item)
            try await model.loadAsync()
            return BasicPreview(model)
        }

        if item.isFolder {
            let model = FolderPreviewViewModel(item, infoPaneViewModel: self)
            try await model.loadAsync()
            if shellPage?.selectedItems.isEmpty == true, item.fileTags.isEmpty, let path = item.itemPath {
                item.fileTags = (try? FileTagsHelper.readFileTag(path)) ?? []
            }
            return FolderPreview(model)
        }

        guard let fileExtension = item.fileExtension, !fileExtension.isEmpty else { return nil }

        if item.syncStatusUI.syncStatus == .fileOnline && !downloadItem {
            showCloudItemButton = true
            return nil
        }

        let ext = fileExtension.lowercased()

        if shellPage?.pageType != .zipFolder && (FileExtensionHelpers.isAudioFile(ext) || FileExtensionHelpers.isVideoFile(ext)) {
            let model = MediaPreviewViewModel(item)
            try await model.loadAsync()
            return MediaPreview(model)
        }

        if FileExtensionHelpers.isMarkdownFile(ext) {
            let model = MarkdownPreviewViewModel(item)
            try await model.loadAsync()
            return MarkdownPreview(model)
        }

        if FileExtensionHelpers.isImagePreviewFile(ext) {
            let model = ImagePreviewViewModel(item)
            try await model.loadAsync()
            return ImagePreview(model)
        }

        if FileExtensionHelpers.isTextFile(ext) {
            let model = TextPreviewViewModel(item)
            try await model.loadAsync()
            return TextPreview(model)
        }

        // macOS: upstream comments out its PDF and HTML previews and leaves both to the Windows preview handlers;
        // PDFKit and WebKit render them here in the same order.
        if FileExtensionHelpers.isPdfFile(ext) {
            let model = PDFPreviewViewModel(item)
            try await model.loadAsync()
            return PDFPreview(model)
        }

        if FileExtensionHelpers.isHtmlFile(ext) {
            let model = HtmlPreviewViewModel(item)
            try await model.loadAsync()
            return HtmlPreview(model)
        }

        if CodePreviewViewModel.isCodeFile(ext) {
            let model = CodePreviewViewModel(item)
            try await model.loadAsync()
            return CodePreview(model)
        }

        // macOS: upstream falls back to the rich-text control when a Windows preview handler fails; QLPreviewView
        // reports no failure, so rich text is read before Quick Look gets the item.
        if RichTextPreviewViewModel.documentTypes[ext] != nil {
            let model = RichTextPreviewViewModel(item)
            try await model.loadAsync()
            return RichTextPreview(model)
        }

        if !FileExtensionHelpers.isFontFile(ext) && !FileExtensionHelpers.isExecutableFile(ext) && !item.isExecutable,
           ShellPreviewViewModel.findPreviewHandlerFor(ext) {
            let model = ShellPreviewViewModel(item)
            try await model.loadAsync()
            return ShellPreview(model)
        }

        return await TextPreviewViewModel.tryLoadAsTextAsync(item)
    }

    func updateSelectedItemPreviewAsync(downloadItem: Bool = false) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.updateSelectedItemPreviewCoreAsync(downloadItem) }
    }

    private func updateSelectedItemPreviewCoreAsync(_ downloadItem: Bool) async {
        let selectedCount = shellPage?.selectedItems.count ?? 0
        if shellPage?.pageType == .releaseNotes || shellPage?.pageType == .settings {
            previewPaneState = .noPreviewOrDetailsAvailable
            previewPaneContent = nil
        } else if let selectedItem, selectedCount == 1 {
            selectedItem.fileDetails = nil
            do {
                previewPaneState = .loadingPreview
                // macOS: upstream types browsable zips as folders, so their archive details load on the Details tab too;
                // this port lists them as files.
                if selectedTab == .preview || selectedItem.isFolder || selectedItem.isArchive {
                    try await loadPreviewControlAsync(downloadItem)
                } else {
                    await loadBasicPreviewAsync()
                }
            } catch {
                BasePreviewModel.logger.debug("\(error)")
                guard !Task.isCancelled else { return }
                // If initial loading fails, attempt to load a basic preview (thumbnail and details only)
                // If that fails, revert to no preview/details available as long as the item is not a shortcut or folder
                if !selectedItem.isShortcut && !selectedItem.isFolder && !selectedItem.isArchive {
                    await loadBasicPreviewAsync()
                    return
                }
                previewPaneContent = nil
                previewPaneState = .noPreviewOrDetailsAvailable
            }
        } else if selectedCount > 0 {
            previewPaneContent = nil
            previewPaneState = .noPreviewOrDetailsAvailable
        } else {
            selectedItem?.fileDetails = nil
            guard let currentFolder = shellPage?.folder else {
                previewPaneContent = nil
                previewPaneState = .noItemSelected
                return
            }
            do {
                previewPaneState = .loadingPreview
                selectedItem = currentFolder
                try await loadPreviewControlAsync(downloadItem)
            } catch {
                BasePreviewModel.logger.debug("\(error)")
                guard !Task.isCancelled else { return }
                previewPaneContent = nil
                previewPaneState = .noPreviewOrDetailsAvailable
            }
        }
    }

    private func previewSettingsServiceOnPropertyChangedEvent(_ key: String) {
        if key == "SelectedTab" {
            propertyChanged.send("selectedTab")
            // The preview will need refreshing as the file details won't be accurate
            if shouldPreviewPaneBeActive { updateSelectedItemPreviewAsync() }
        } else if key == "IsInfoPaneEnabled" {
            if !isEnabled { unloadPreview() }
            propertyChanged.send("isEnabled")
        }
    }

    private func loadBasicPreviewAsync() async {
        guard let selectedItem else { return }
        let basicModel = BasicPreviewViewModel(selectedItem)
        do {
            try await basicModel.loadAsync()
        } catch {
            BasePreviewModel.logger.debug("\(error)")
            return
        }
        guard !Task.isCancelled else { return }
        previewPaneContent = BasicPreview(basicModel)
        previewPaneState = selectedDriveItem != nil ? .driveStorageDetailsAvailable : .previewAndDetailsAvailable
    }

    func unloadPreview() {
        selectionTask?.cancel()
        loadTask?.cancel()
        previewPaneContent = nil
    }

    func toggleMediaPlayback() -> Bool {
        guard let mediaPreviewContent = previewPaneContent as? MediaPreview else { return false }
        mediaPreviewContent.viewModel.togglePlayback()
        return true
    }

    private func setDriveItem() {
        guard let path = selectedItem?.itemPath else {
            selectedDriveItem = nil
            return
        }
        let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        selectedDriveItem = drivesViewModel?.drives.first {
            $0.path.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == normalizedPath
        }
    }
}
