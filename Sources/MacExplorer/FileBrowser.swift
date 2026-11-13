import AppKit
import ExplorerCore

// Native adaptation of Files 37506839c60b405b5d6c4966052666842121bca9:
// DetailsLayoutPage.xaml:943,1019; Constants.cs:70 (Files Community, MIT headers).
// Dim glyphs rather than the label view so its selection background stays opaque.
@MainActor
enum CutPresentation {
    static let opacity: CGFloat = 0.4

    static func apply(_ item: NSCollectionViewItem, cut: Bool) {
        item.imageView?.alphaValue = cut ? opacity : 1
        item.textField?.textColor = (item.isSelected ? NSColor.alternateSelectedControlTextColor : .labelColor)
            .withAlphaComponent(cut ? opacity : 1)
    }
}

enum DetailsColumn: String, CaseIterable {
    case modified, created, kind, size, tags, git, path, gitAuthorDetails, gitDateDetails, gitMessageDetails, gitSHADetails

    static let commitColumns: [Self] = [.gitDateDetails, .gitMessageDetails, .gitAuthorDetails, .gitSHADetails]
    var isCommit: Bool { Self.commitColumns.contains(self) }
    var defaultVisible: Bool { self != .created }
}

@MainActor
private final class DetailsHeader: NSTableHeaderView {
    var columnMenu: (() -> NSMenu?)?
    var beginTracking: (() -> Void)?
    var endTracking: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? { columnMenu?() }
    override func mouseDown(with event: NSEvent) {
        beginTracking?()
        defer { endTracking?() }
        super.mouseDown(with: event)
    }
}

@MainActor
private final class DetailsColumnAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func invoke(_ sender: NSMenuItem) { run() }
}

@MainActor
private final class BrowserSurface: NSView {
    var didLayout: (() -> Void)?
    var visibilityChanged: (() -> Void)?
    override func layout() { super.layout(); didLayout?() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); visibilityChanged?() }
    override func viewDidHide() { super.viewDidHide(); visibilityChanged?() }
    override func viewDidUnhide() { super.viewDidUnhide(); visibilityChanged?() }
}

@MainActor
private final class GroupHeaderFlowLayout: NSCollectionViewFlowLayout {
    var wrapsPathHeaders = false

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        super.shouldInvalidateLayout(forBoundsChange: newBounds) ||
            (wrapsPathHeaders && newBounds.width != collectionView?.bounds.width)
    }

    override func invalidationContext(forBoundsChange newBounds: NSRect) -> NSCollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if wrapsPathHeaders, newBounds.width != collectionView?.bounds.width,
           let flowContext = context as? NSCollectionViewFlowLayoutInvalidationContext {
            flowContext.invalidateFlowLayoutDelegateMetrics = true
            flowContext.invalidateFlowLayoutAttributes = true
        }
        return context
    }
}

@MainActor
private final class BrowserStatus: NSTextField {
    override var stringValue: String {
        didSet { toolTip = stringValue }
    }
}

@MainActor
final class DetailsGlyphImageView: NSImageView {
    // Metadata glyphs reserve a fixed icon box instead of the symbol's baseline metrics.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

@MainActor
final class FileCell: NSTableCellView {
    var metadata = false
    private var showsGitStatus = false

    func configureGitStatus(_ status: GitItemStatus) {
        showsGitStatus = true
        isCutSource = false
        let symbol: String?
        switch status.kind {
        case .clean, .summary: symbol = nil
        case .added: symbol = "plus.circle"
        case .deleted: symbol = "minus.circle"
        case .modified: symbol = "pencil.circle"
        case .untracked: symbol = "questionmark.circle"
        case .conflict: symbol = "exclamationmark.triangle"
        case .renamed: symbol = "arrow.right.circle"
        case .staged: symbol = "checkmark.circle"
        }
        if imageView == nil {
            let image = DetailsGlyphImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            image.imageScaling = .scaleProportionallyUpOrDown
            addSubview(image)
            imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                image.centerYAnchor.constraint(equalTo: centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: DetailsCellPresentation.gitGlyphSize),
                image.heightAnchor.constraint(equalToConstant: DetailsCellPresentation.gitGlyphSize)
            ])
        }
        imageView?.image = symbol.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: status.title)?
                .withSymbolConfiguration(.init(pointSize: DetailsCellPresentation.gitGlyphSize, weight: .regular))
        }
        imageView?.isHidden = symbol == nil
        let title = status.title.isEmpty ? nil : status.title
        toolTip = title
        imageView?.toolTip = title
        textField?.toolTip = title
        textField?.stringValue = symbol == nil ? status.title : ""
        textField?.isHidden = symbol != nil
        setAccessibilityElement(title != nil)
        setAccessibilityRole(symbol == nil ? .staticText : .image)
        setAccessibilityLabel(title)
        setAccessibilityValue(title)
        setAccessibilityHelp(title)
        imageView?.setAccessibilityElement(false)
        textField?.setAccessibilityElement(false)
        textField?.setAccessibilityLabel(nil)
        textField?.setAccessibilityValue(nil)
        updateTextColor()
    }
    var isCutSource = false { didSet { updateTextColor() } }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateTextColor() }
    }
    private func updateTextColor() {
        let color: NSColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor :
            (metadata ? .secondaryLabelColor : .labelColor)
        textField?.textColor = color.withAlphaComponent(isCutSource ? CutPresentation.opacity : 1)
        imageView?.alphaValue = isCutSource ? CutPresentation.opacity : 1
        if showsGitStatus {
            imageView?.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .labelColor
        }
    }
}

@MainActor
final class FileList: NSTableView {
    var rename: (() -> Void)?
    var preview: (() -> Void)?
    var prepareContext: ((Int) -> Void)?
    var cancelSpring: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        prepareContext?(row(at: convert(event.locationInWindow, from: nil)))
        return super.menu(for: event)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { cancelSpring?(); super.draggingExited(sender) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if event.keyCode == 36 { rename?(); return }
            if event.keyCode == 49 { preview?(); return }
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class FileIcons: NSCollectionView {
    override func setFrameSize(_ newSize: NSSize) {
        let previousWidth = bounds.width
        super.setFrameSize(newSize)
        guard bounds.width != previousWidth,
              let layout = collectionViewLayout as? GroupHeaderFlowLayout else { return }
        // Flow layout can query sizes before super updates the collection's width.
        let context = NSCollectionViewFlowLayoutInvalidationContext()
        context.invalidateFlowLayoutDelegateMetrics = true
        context.invalidateFlowLayoutAttributes = true
        layout.invalidateLayout(with: context)
        needsLayout = true
    }
    var rename: (() -> Void)?
    var preview: (() -> Void)?
    var prepareContext: ((IndexPath?) -> Void)?
    var cancelSpring: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        prepareContext?(indexPathForItem(at: convert(event.locationInWindow, from: nil)))
        return super.menu(for: event)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { cancelSpring?(); super.draggingExited(sender) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if event.keyCode == 36 { rename?(); return }
            if event.keyCode == 49 { preview?(); return }
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class FileIcon: NSCollectionViewItem {
    private var iconWidth: NSLayoutConstraint!
    private var iconHeight: NSLayoutConstraint!
    override func prepareForReuse() {
        super.prepareForReuse()
        (imageView as? FileThumbnail)?.cancel()
    }
    func configure(_ entry: FileEntry, size: CGFloat) {
        iconWidth.constant = size
        iconHeight.constant = size
        textField?.font = .systemFont(ofSize: ExplorerSettingsValues(defaults: .standard).textSize)
        textField?.stringValue = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        (imageView as? FileThumbnail)?.display(entry, size: size)
    }
    override func loadView() {
        view = NSView()
        let icon = FileThumbnail()
        icon.imageScaling = .scaleProportionallyUpOrDown
        let label = NSTextField(wrappingLabelWithString: "")
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.font = .systemFont(ofSize: ExplorerSettingsValues(defaults: .standard).textSize)
        for child in [icon, label] as [NSView] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        imageView = icon
        textField = label
        iconWidth = icon.widthAnchor.constraint(equalToConstant: 48)
        iconHeight = icon.heightAnchor.constraint(equalToConstant: 48)
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            iconWidth, iconHeight,
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 8), label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)
        ])
    }
    override var isSelected: Bool {
        didSet {
            textField?.backgroundColor = isSelected ? .selectedContentBackgroundColor : .clear
            textField?.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
            textField?.drawsBackground = isSelected
        }
    }
}

@MainActor
final class FileListItem: NSCollectionViewItem {
    private var iconWidth: NSLayoutConstraint!
    private var iconHeight: NSLayoutConstraint!

    override func loadView() {
        view = NSView()
        let icon = FileThumbnail()
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingMiddle
        for child in [icon, label] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        imageView = icon
        textField = label
        iconWidth = icon.widthAnchor.constraint(equalToConstant: 24)
        iconHeight = icon.heightAnchor.constraint(equalToConstant: 24)
        NSLayoutConstraint.activate([
            iconWidth, iconHeight,
            icon.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    func configure(_ entry: FileEntry, size: CGFloat) {
        iconWidth.constant = size
        iconHeight.constant = size
        textField?.font = .systemFont(ofSize: ExplorerSettingsValues(defaults: .standard).textSize)
        textField?.stringValue = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        (imageView as? FileThumbnail)?.display(entry, size: size)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        (imageView as? FileThumbnail)?.cancel()
    }

    override var isSelected: Bool {
        didSet {
            textField?.drawsBackground = isSelected
            textField?.backgroundColor = isSelected ? .selectedContentBackgroundColor : .clear
            textField?.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
        }
    }
}

@MainActor
final class FileBrowser: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSMenuDelegate {
    private weak var cutClipboard: CutClipboard?
    private var cutObservation: UUID?
    private(set) var cutSourceURLs: Set<URL> = []

    func observeCutSources(_ clipboard: CutClipboard) {
        guard cutClipboard !== clipboard else { return }
        if let cutObservation { cutClipboard?.removeSourceObserver(cutObservation) }
        cutClipboard = clipboard
        cutObservation = clipboard.observeSources(owner: self) { [weak self] urls in
            self?.cutSourceURLs = Set(urls.map(\.standardizedFileURL))
            self?.refreshCutPresentation()
        }
        for column in columnHistory { column.browser.observeCutSources(clipboard) }
    }

    private func refreshCutPresentation() {
        guard isViewLoaded else { return }
        let rows = table.rows(in: table.visibleRect)
        if rows.location != NSNotFound,
           let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "name" }) {
            for row in rows.location..<NSMaxRange(rows) where entries.indices.contains(row) {
                guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) as? FileCell else { continue }
                cell.isCutSource = cutSourceURLs.contains(entries[row].url.standardizedFileURL)
            }
        }
        for path in collection.indexPathsForVisibleItems() {
            guard let index = entryIndex(at: path), let item = collection.item(at: path) else { continue }
            CutPresentation.apply(item, cut: cutSourceURLs.contains(entries[index].url.standardizedFileURL))
        }
    }

    let gitCommitDetails: GitCommitDetails
    private var commitListingToken: UUID?
    private var commitListingFolder: URL?
    private var commitListingSearch = false
    private var commitViewportObserver: (any NSObjectProtocol)?
    private var commitFitStrings: [Data: [DetailsColumn: String]] = [:]

    init(commitFactory: GitCommitDetails.Factory = { GitCommitDetails.make() },
         dateRenderer: DateLabelRenderer = DateLabelRenderer(), dateNow: @escaping () -> Date = Date.init) {
        self.dateRenderer = dateRenderer
        self.dateNow = dateNow
        let format = DateTimeFormat(defaults: .standard)
        dateTimeFormat = format
        dateSnapshot = dateRenderer.snapshot(format: format, now: dateNow())
        galleryPreview = FileGalleryPreview(frame: NSRect(x: 0, y: 0, width: 400, height: 400), dateSnapshot: dateSnapshot)
        gitCommitDetails = commitFactory()
        super.init(nibName: nil, bundle: nil)
        gitCommitDetails.refreshPresentation(dateSnapshot: dateSnapshot)
        gitCommitDetails.changed = { [weak self] in self?.reloadCommitCells() }
    }
    required init?(coder: NSCoder) { fatalError("Programmatic file browser") }

    var commitColumnsAvailable: Bool {
        !acceptedSearchResults && !showingHome && !isSuspended && !entries.isEmpty && gitCommitDetails.columnAvailable
    }
    func resumeAcceptedCommitPresentation() {
        gitCommitDetails.resumeAccepted()
        updateCommitViewport()
    }

    func updateCommitViewport() {
        guard isViewLoaded else { return }
        // Projected settings/search context can precede display of the matching rows.
        let matches = commitListingFolder.map(GitCommitDetails.key) == acceptedColumnFolder.map(GitCommitDetails.key)
            && commitListingSearch == acceptedSearchResults
        let eligible = matches && viewMode == .details && !showingHome && !isSuspended
            && DetailsColumn.commitColumns.contains { desiredDetailsColumns[$0.rawValue] == true }
        let rows = table.rows(in: table.visibleRect)
        let urls: [URL]
        if rows.location == NSNotFound { urls = [] }
        else { urls = (min(entries.count, max(0, rows.location))..<min(entries.count, NSMaxRange(rows))).prefix(64).map { entries[$0].url } }
        gitCommitDetails.update(visibleURLs: urls, eligible: eligible)
    }

    private func reloadCommitCells() {
        guard isViewLoaded else { return }
        let strings = gitCommitDetails.strings.mapValues { fields in
            fields.filter { field in
                desiredDetailsColumns[field.key.rawValue] == true && commitColumnsAvailable
            }
        }.filter { !$0.value.isEmpty }
        let stringsChanged = commitFitStrings != strings
        commitFitStrings = strings
        if stringsChanged { invalidateDetailsSizing() }
        widthSuppression += 1
        for id in DetailsColumn.commitColumns {
            if let column = table.tableColumn(withIdentifier: .init(id.rawValue)) {
                column.isHidden = [.gallery, .list, .columns].contains(viewMode)
                    || desiredDetailsColumns[id.rawValue] != true || !commitColumnsAvailable
            }
        }
        widthSuppression -= 1
        let rows = table.rows(in: table.visibleRect)
        let columns = IndexSet(table.tableColumns.indices.filter {
            let column = table.tableColumns[$0]
            return DetailsColumn(rawValue: column.identifier.rawValue)?.isCommit == true && !column.isHidden
        })
        if rows.location != NSNotFound, !columns.isEmpty {
            table.reloadData(forRowIndexes: IndexSet(integersIn: (min(entries.count, max(0, rows.location))..<min(entries.count, NSMaxRange(rows)))),
                             columnIndexes: columns)
        }
        if stringsChanged { scheduleAutomaticDetailsFit() }
    }

    let table = FileList()
    let collection = FileIcons()
    let status: NSTextField = BrowserStatus(labelWithString: "Open a folder to begin")
    let message = NSTextField(wrappingLabelWithString: "")
    let activity = NSButton(title: "Activity", target: nil, action: #selector(ExplorerWindow.showActivity(_:)))
    private let tableScroll = NSScrollView()
    private let iconScroll = NSScrollView()
    private let gallerySplit = NSSplitView()
    private let galleryPreview: FileGalleryPreview
    private var detailsHeader: NSTableHeaderView?
    private(set) var desiredDetailsColumns = Dictionary(uniqueKeysWithValues: DetailsColumn.allCases.map { ($0.rawValue, $0.defaultVisible) })
    private(set) var detailsColumnsAreExplicit = false
    private(set) var acceptedColumnFolder: URL?
    private(set) var acceptedSearchResults = false
    var pathColumnAvailable: Bool { acceptedSearchResults && !showingHome && !isSuspended }
    var gitStatusColumnAvailable: Bool {
        git != nil && gitStatusFolder != nil && gitStatusFolder == acceptedColumnFolder
            && gitStatusFolder == directoryURL?.standardizedFileURL
            && !acceptedSearchResults && !showingHome && !isSuspended
    }

    // Files 37506839: DetailsLayoutPage.xaml.cs:402-405 (Files Community, MIT).
    // Only the guarded first snapshot may replace the accepted request context.
    func acceptDetailsSearchContext(_ options: BrowseOptions) {
        let searchResults = !options.query.isEmpty || options.recursive
        guard acceptedSearchResults != searchResults else { return }
        acceptedSearchResults = searchResults
        projectDetailsColumns()
    }

    var detailsColumnMenu: (() -> NSMenu?)?
    var detailsWidthEditContext: (() -> DetailsWidthEditContext?)?
    private(set) var desiredDetailsWidths = DetailsSizingColumn.defaults
    private(set) var explicitDetailsWidthIDs: Set<String> = []
    private var detailsWidthRevisions = Dictionary(uniqueKeysWithValues: DetailsSizingColumn.allCases.map { ($0.rawValue, UUID()) })
    private var widthSuppression = 0
    private var sizingRevision = UUID()
    private(set) var detailsModeIdentity = UUID()
    private var headerTracking: (context: DetailsWidthEditContext, revision: UUID, candidate: DetailsSizingColumn?, fit: DetailsSizingColumn?)?
    private(set) var detailsFitTask: Task<Void, Never>?
    private(set) var automaticDetailsFitTask: Task<Void, Never>?
    var detailsAutoFit = DetailsAutoFit() {
        willSet { cancelAutomaticDetailsFit() }
    }
    private(set) var automaticallyFitsDetailsColumns = false
    private var automaticFitIdentity = UUID()
    private var automaticListingAccepted = false
    private struct DetailsFitSnapshot {
        let revision: UUID
        let entries: [FileEntry]
        let presentation: DetailsCellPresentation
        let columns: [DetailsSizingColumn]
        let headers: [String: CGFloat]
        let widthRevisions: [String: UUID]
        let context: DetailsWidthEditContext
    }
    private var statusToSlider: NSLayoutConstraint!
    private var statusToActivity: NSLayoutConstraint!

    enum ViewMode: String, CaseIterable {
        case details, icons, gallery, columns, list, tiles
        var title: String { rawValue.capitalized }
    }

    var viewMode: ViewMode = .details {
        didSet {
            if viewMode != oldValue {
                detailsModeIdentity = UUID()
                invalidateDetailsSizing()
            }
            guard isViewLoaded, viewMode != oldValue else { return }
            applyViewMode(previous: oldValue)
            synchronizeDateClock()
            viewModeChanged?(viewMode)
            scheduleAutomaticDetailsFit()
        }
    }
    var viewModeChanged: ((ViewMode) -> Void)?

    typealias IconGrouping = FileGrouping

    var iconGrouping: IconGrouping = .none {
        didSet {
            guard iconGrouping != oldValue else { return }
            reloadGrouping()
        }
    }
    var groupDirection: FileGroupDirection = .ascending {
        didSet {
            guard groupDirection != oldValue else { return }
            reloadGrouping()
        }
    }
    var groupDateUnit: FileGroupDateUnit = .year {
        didSet {
            guard groupDateUnit != oldValue else { return }
            reloadGrouping()
        }
    }
    private var iconSections: [FileGroup] = []
    private let groupHeaderSizing = FileGroupHeader(frame: .zero)

    private var usesCollection: Bool { [.icons, .list, .tiles].contains(viewMode) }
    var preferredFirstResponder: NSView { showingHome ? home.preferredFirstResponder : (usesCollection ? collection : table) }
    let sizeSlider = NSSlider(value: 48, minValue: 24, maxValue: 128, target: nil, action: nil)
    var iconSize: CGFloat = 48 {
        didSet {
            if iconSize != oldValue { invalidateDetailsSizing() }
            let bounded = min(128, max(24, iconSize))
            if iconSize != bounded { iconSize = bounded }
            guard isViewLoaded else { return }
            sizeSlider.doubleValue = Double(iconSize)
            updateItemSize()
            if iconSize != oldValue { scheduleAutomaticDetailsFit() }
        }
    }
    private let columnsScroll = NSScrollView()
    private let columnsStack = NSStackView()
    private var columnHistory: [(url: URL, browser: FileBrowser)] = []
    private var directoryURL: URL?
    private var pendingDirectory: URL?
    private var columnSelection: [FileEntry]?
    private var currentColumnConstraints: [NSLayoutConstraint] = []
    var sizeChanged: ((CGFloat) -> Void)?
    @objc private func changeSize(_ sender: NSSlider) {
        iconSize = CGFloat(sender.doubleValue)
        sizeChanged?(iconSize)
    }
    private func updateItemSize() {
        table.rowHeight = [.list, .columns].contains(viewMode) ? max(24, iconSize * 0.4 + 4) : max(30, iconSize * 0.5 + 8)
        for item in columnHistory { item.browser.iconSize = iconSize }
        if let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout {
            if viewMode == .list {
                layout.itemSize = NSSize(width: 280, height: table.rowHeight)
                layout.sectionInset = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
                layout.minimumLineSpacing = 0
            } else {
                layout.itemSize = NSSize(width: viewMode == .tiles ? max(240, iconSize + 180) : max(100, iconSize + 48), height: viewMode == .tiles ? max(80, iconSize + 24) : iconSize + 64)
                layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
                layout.minimumLineSpacing = 12
            }
            layout.invalidateLayout()
        }
        collection.setAccessibilityLabel(viewMode == .list ? "File list" : viewMode == .tiles ? "File cards" : "File icons")
        table.reloadData()
        collection.reloadData()
        synchronizeSelection()
    }
    let home = HomeView()
    private(set) var showingHome = false
    private(set) var isSuspended = false
    var entries: [FileEntry] = [] {
        didSet {
            detailsTagEntriesIdentity = UUID()
            invalidateDetailsSizing()
            cacheDetailsGitStatuses()
        }
    }
    var selectionChanged: (([FileEntry]) -> Void)?
    var captureDetailsTagActivation: ((URL, UUID) -> ((FileTag) -> Void)?)?
    var tagActivationChanged: (() -> Void)?
    var captureDetailsTagRemoval: ((URL, UUID) -> ((DetailsTagRemovalRequest) -> Void)?)?
    private var detailsTagEntriesIdentity = UUID()
    // Retained rows can regain fresh actions without becoming a new accepted listing.
    private(set) var detailsTagActionEpoch: UUID?

    func revokeDetailsTagActions() {
        detailsTagActionEpoch = nil
        tagActivationChanged?()
    }

    func acceptDetailsTagActions() { detailsTagActionEpoch = UUID() }

    func captureSelectedTagActivation(for entry: FileEntry) -> ((FileTag) -> Void)? {
        guard selected == [entry], let folder = acceptedColumnFolder,
              let listing = commitListingToken, let epoch = detailsTagActionEpoch,
              let activate = captureDetailsTagActivation?(folder, listing) else { return nil }
        let rowsAreCurrent = retainedDetailsTagRowsAreCurrent(listing: listing)
        guard rowsAreCurrent() else { return nil }
        return { [weak self] tag in
            guard let self, self.detailsTagActionEpoch == epoch, rowsAreCurrent(),
                  self.selected == [entry], entry.tags.contains(tag) else { return }
            activate(tag)
        }
    }

    func retainedDetailsTagRowsAreCurrent(listing: UUID?) -> @MainActor () -> Bool {
        let identity = detailsTagEntriesIdentity
        let selection = selected
        let folder = acceptedColumnFolder
        return { [weak self] in
            guard let self else { return false }
            return self.detailsTagEntriesIdentity == identity && self.selected == selection &&
                self.commitListingToken == listing && self.acceptedColumnFolder == folder &&
                self.directoryURL?.standardizedFileURL == folder &&
                !self.isSuspended && !self.showingHome && !self.acceptedSearchResults
        }
    }

    func rebindVisibleDetailsTagActions() {
        tagActivationChanged?()
        guard let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "tags" }) else { return }
        let visible = table.rows(in: table.visibleRect)
        guard visible.location != NSNotFound, visible.length > 0 else { return }
        for row in visible.location..<NSMaxRange(visible) where entries.indices.contains(row) {
            if let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) as? DetailsTagCell {
                bindDetailsTagCell(cell, row: row)
            }
        }
    }
    private var detailsTagRemovalRefresh: (listing: UUID, selection: [FileEntry])?
    private var presentedListingContext: (folder: URL, options: BrowseOptions, token: UUID)?
    private(set) var isDeliveringListingRefresh = false

    func preserveDetailsTagSelectionPresentation(for listing: UUID) {
        detailsTagRemovalRefresh = (listing, selected)
    }
    var open: ((FileEntry) -> Void)?
    var sortChanged: ((SortField, Bool) -> Void)?
    var receiveDrop: (([URL], URL?, NSEvent.ModifierFlags, NSDragOperation) -> Bool)?
    var springOpen: ((URL) -> Void)?
    private var springTask: Task<Void, Never>?
    private var springFolder: URL?
    private var git: GitSnapshot?
    private var gitStatusFolder: URL?
    private var detailsGitStatuses: [String: GitItemStatus] = [:]
    var icons: Bool {
        get { viewMode == .icons }
        set { viewMode = newValue ? .icons : .details }
    }
    private var selectedIDs: Set<String> = []
    private var updatingSelection = false
    private var preparingContext = false
    private let dateRenderer: DateLabelRenderer
    private let dateNow: () -> Date
    private var dateSnapshot: DateLabelSnapshot
    private(set) var dateTimeFormat: DateTimeFormat
    private var dateTimer: Timer?
    private var dateWindowObservers: [any NSObjectProtocol] = []
    var dateClockIsRunning: Bool { dateTimer != nil }

    var dateClockEligible: Bool {
        guard isViewLoaded, dateTimeFormat == .application,
              (viewMode == .details || (viewMode == .gallery && selected.count == 1)),
              !showingHome, !isSuspended, !entries.isEmpty,
              !view.isHiddenOrHasHiddenAncestor, let window = view.window,
              window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) else { return false }
        return window.tabGroup.map { $0.selectedWindow === window } ?? true
    }

    func setDateTimeFormat(_ format: DateTimeFormat) {
        guard dateTimeFormat != format else { return }
        dateTimeFormat = format
        refreshDateLabels()
        invalidateDetailsSizing()
        scheduleAutomaticDetailsFit()
        synchronizeDateClock()
    }

    func dateClockTick() {
        guard dateClockEligible else { stopDateClock(); return }
        refreshDateLabels()
    }

    private func refreshDateLabels() {
        dateSnapshot = dateRenderer.snapshot(format: dateTimeFormat, now: dateNow())
        // Reproject the existing outcomes only; viewport updates can start a reader.
        gitCommitDetails.refreshPresentation(dateSnapshot: dateSnapshot, notify: false)
        galleryPreview.setDateSnapshot(dateSnapshot)
        guard isViewLoaded else { return }
        let rows = table.rows(in: table.visibleRect)
        let columns = table.tableColumns.indices.filter {
            let column = table.tableColumns[$0]
            return !column.isHidden && ["modified", "created", "gitDateDetails"].contains(column.identifier.rawValue)
        }
        guard rows.location != NSNotFound, !columns.isEmpty else { return }
        let range = min(entries.count, max(0, rows.location))..<min(entries.count, NSMaxRange(rows))
        for row in range {
            for index in columns {
                guard let cell = table.view(atColumn: index, row: row, makeIfNecessary: false) as? NSTableCellView else { continue }
                let field = table.tableColumns[index].identifier.rawValue
                let text: String
                switch field {
                case "modified": text = dateSnapshot.string(from: entries[row].modified)
                case "created": text = dateSnapshot.string(from: entries[row].created)
                default: text = gitCommitDetails.cell(for: entries[row].url, column: .gitDateDetails).text
                }
                cell.textField?.stringValue = text
                cell.toolTip = field == "gitDateDetails"
                    ? gitCommitDetails.cell(for: entries[row].url, column: .gitDateDetails).tooltip : text
            }
        }
    }

    private func stopDateClock() {
        dateTimer?.invalidate()
        dateTimer = nil
    }

    private func synchronizeDateClock() {
        guard dateClockEligible else { stopDateClock(); return }
        guard dateTimer == nil else { return }
        refreshDateLabels()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dateClockTick() }
        }
        dateTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        synchronizeDateClock()
    }

    override func viewDidDisappear() {
        stopDateClock()
        super.viewDidDisappear()
    }
    var selected: [FileEntry] { isSuspended ? [] : showingHome ? home.selected : (columnSelection ?? entries.filter { selectedIDs.contains($0.id) }) }

    func suspendFolderSurface() {
        stopDateClock()
        gitCommitDetails.stop()
        revokeAutomaticDetailsFitListing()
        loadViewIfNeeded()
        isSuspended = true
        presentedListingContext = nil
        projectDetailsColumns()
        springTask?.cancel()
        springTask = nil
        springFolder = nil
        directoryURL = nil
        pendingDirectory = nil
        columnSelection = nil
        selectedIDs = []
        entries = []
        git = nil
        showingHome = false
        for column in columnHistory { column.browser.suspendFolderSurface() }
        removeHistoryColumns(from: 0)
        func cancelThumbnails(in view: NSView) {
            (view as? FileThumbnail)?.cancel()
            for child in view.subviews { cancelThumbnails(in: child) }
        }
        cancelThumbnails(in: view)
        galleryPreview.clearPreview()
        rebuildIconSections()
        table.reloadData()
        collection.reloadData()
        synchronizeSelection()
        view.isHidden = true
        selectionChanged?([])
    }

    func resumeFolderSurface() {
        let wasSuspended = isSuspended
        isSuspended = false
        if wasSuspended {
            gitCommitDetails.resumeSurface()
            projectDetailsColumns()
        }
        view.isHidden = false
        synchronizeDateClock()
    }

    override func loadView() {
        let surface = BrowserSurface()
        surface.visibilityChanged = { [weak self] in self?.synchronizeDateClock() }
        surface.didLayout = { [weak self] in
            self?.updateColumnsGeometry()
            self?.projectReducedNameWidth()
            self?.updateCommitViewport()
            self?.synchronizeDateClock()
        }
        view = surface
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didMiniaturizeNotification] {
            dateWindowObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.synchronizeDateClock() }
            })
        }
        dateWindowObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] notification in
            let closedWindow = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, closedWindow === self.view.window else { return }
                self.stopDateClock()
            }
        })
        table.style = .fullWidth
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.rowHeight = 30
        for (name, field, width) in [("Name", SortField.name, 250.0), ("Date Modified", .modified, 140.0), ("Date Created", .created, 140.0), ("Kind", .kind, 110.0), ("Size", .size, 70.0)] {
            let column = NSTableColumn(identifier: .init(field.rawValue))
            column.title = name
            column.width = width
            column.minWidth = field == .name ? 150 : 70
            column.maxWidth = DetailsSizingColumn(rawValue: field.rawValue)!.maximum
            column.resizingMask = .userResizingMask
            column.isHidden = field == .created && !UserDefaults.standard.bool(forKey: "column.created")
            column.sortDescriptorPrototype = NSSortDescriptor(key: field.rawValue, ascending: true)
            table.addTableColumn(column)
        }
        for (title, id, width) in [("Tags", "tags", 100.0), ("Git Status", "git", 110.0), ("Date Committed", "gitDateDetails", 200.0), ("Commit Message", "gitMessageDetails", 200.0), ("Last Commit Author", "gitAuthorDetails", 200.0), ("Commit SHA", "gitSHADetails", 200.0), ("Path", "path", 200.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = 70
            column.maxWidth = DetailsSizingColumn(rawValue: id)!.maximum
            column.resizingMask = .userResizingMask
            column.isHidden = id == "git" || id == "path"
            if id == "tags" || id == "path" { column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true) }
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelection)
        table.setAccessibilityLabel("Files")
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        collection.menu = menu
        table.prepareContext = { [weak self] row in
            guard let self else { return }
            self.preparingContext = true
            defer { self.preparingContext = false }
            if row < 0 { self.table.deselectAll(nil) }
            else if !self.table.selectedRowIndexes.contains(row) { self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        }
        collection.prepareContext = { [weak self] index in
            guard let self else { return }
            self.preparingContext = true
            defer { self.preparingContext = false }
            if let index, !self.collection.selectionIndexPaths.contains(index) { self.collection.selectionIndexPaths = [index] }
            else if index == nil { self.collection.selectionIndexPaths = [] }
            self.updateIconSelection()
        }
        table.cancelSpring = { [weak self] in self?.springTask?.cancel(); self?.springFolder = nil }
        collection.cancelSpring = table.cancelSpring
        let layout = GroupHeaderFlowLayout()
        layout.itemSize = NSSize(width: 120, height: 112)
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 12
        collection.collectionViewLayout = layout
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [.textBackgroundColor]
        collection.register(FileIcon.self, forItemWithIdentifier: .init("FileIcon"))
        collection.register(FileTile.self, forItemWithIdentifier: .init("FileTile"))
        collection.register(FileListItem.self, forItemWithIdentifier: .init("FileListItem"))
        collection.register(FileGroupHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: .init("FileGroupHeader"))
        collection.registerForDraggedTypes([.fileURL])
        collection.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        collection.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        collection.setAccessibilityLabel("File icons")
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(openSelection))
        doubleClick.numberOfClicksRequired = 2
        collection.addGestureRecognizer(doubleClick)
        tableScroll.documentView = table
        iconScroll.documentView = collection
        iconScroll.isHidden = true
        gallerySplit.isVertical = true
        gallerySplit.dividerStyle = .thin
        gallerySplit.addArrangedSubview(tableScroll)
        gallerySplit.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        galleryPreview.isHidden = true
        tableScroll.hasVerticalScroller = true
        tableScroll.hasHorizontalScroller = true
        tableScroll.autohidesScrollers = true
        columnsStack.orientation = .horizontal
        columnsStack.alignment = .top
        columnsStack.spacing = 1
        columnsScroll.documentView = columnsStack
        columnsScroll.hasHorizontalScroller = true
        columnsStack.translatesAutoresizingMaskIntoConstraints = true
        for scroll in [gallerySplit, iconScroll, columnsScroll] as [NSView] {
            scroll.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -38)
            ])
        }
        iconScroll.hasVerticalScroller = true
        iconScroll.autohidesScrollers = true
        addChild(home)
        home.view.translatesAutoresizingMaskIntoConstraints = false
        home.view.isHidden = true
        view.addSubview(home.view)
        NSLayoutConstraint.activate([
            home.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), home.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            home.view.topAnchor.constraint(equalTo: view.topAnchor), home.view.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -38)
        ])
        home.open = { [weak self] in self?.open?($0) }
        home.selectionChanged = { [weak self] in self?.selectionChanged?($0) }
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 14)
        message.isHidden = true
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        status.toolTip = status.stringValue
        activity.bezelStyle = .glass
        activity.borderShape = .roundedRectangle
        activity.controlSize = .regular
        activity.font = .systemFont(ofSize: 12, weight: .medium)
        activity.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: nil)
        activity.imagePosition = .imageLeading
        activity.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        activity.setAccessibilityLabel("File Activity")
        activity.toolTip = "Show file activity"
        activity.heightAnchor.constraint(equalToConstant: 28).isActive = true
        sizeSlider.isContinuous = true
        sizeSlider.target = self
        sizeSlider.action = #selector(changeSize(_:))
        sizeSlider.setAccessibilityLabel("File icon size")
        sizeSlider.toolTip = "File icon size"
        for child in [status, message, activity, sizeSlider] as [NSView] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        statusToSlider = status.trailingAnchor.constraint(lessThanOrEqualTo: sizeSlider.leadingAnchor, constant: -12)
        statusToActivity = status.trailingAnchor.constraint(lessThanOrEqualTo: activity.leadingAnchor, constant: -12)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), status.centerYAnchor.constraint(equalTo: activity.centerYAnchor),
            statusToSlider,
            sizeSlider.widthAnchor.constraint(equalToConstant: 100),
            sizeSlider.trailingAnchor.constraint(equalTo: activity.leadingAnchor, constant: -12),
            sizeSlider.centerYAnchor.constraint(equalTo: activity.centerYAnchor),
            activity.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12), activity.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            message.centerXAnchor.constraint(equalTo: view.centerXAnchor), message.centerYAnchor.constraint(equalTo: home.view.centerYAnchor),
            message.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -48)
        ])
        let header = DetailsHeader(frame: table.headerView?.frame ?? .zero)
        header.columnMenu = { [weak self] in self?.detailsColumnMenu?() }
        header.beginTracking = { [weak self] in self?.beginDetailsHeaderTracking() }
        header.endTracking = { [weak self] in self?.endDetailsHeaderTracking() }
        table.headerView = header
        detailsHeader = header
        tableScroll.contentView.postsBoundsChangedNotifications = true
        commitViewportObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
            object: tableScroll.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateCommitViewport() }
            }
        // Standalone browsers retain the existing global-default behavior.
        updateInheritedDetailsColumns(ExplorerSettingsValues(defaults: .standard).defaultDetailsColumns)
        applyViewMode(previous: .details)
        if cutClipboard == nil, let application = NSApp.delegate as? ExplorerApp { observeCutSources(application.cutClipboard) }
    }

    func setDetailsColumnVisibility(_ column: NSTableColumn, isVisible: Bool) {
        if DetailsColumn(rawValue: column.identifier.rawValue) != nil {
            desiredDetailsColumns[column.identifier.rawValue] = isVisible
        }
        projectDetailsColumns()
    }

    func acceptDetailsColumns(folder: URL, explicit: [String: Bool]?, defaults: [String: Bool]) {
        acceptedColumnFolder = folder.standardizedFileURL
        detailsColumnsAreExplicit = explicit != nil
        desiredDetailsColumns = defaults.merging(explicit ?? [:]) { _, value in value }
        projectDetailsColumns()
    }

    func updateInheritedDetailsColumns(_ defaults: [String: Bool], column: DetailsColumn? = nil) {
        guard !detailsColumnsAreExplicit else { return }
        if let column { desiredDetailsColumns[column.rawValue] = defaults[column.rawValue] ?? column.defaultVisible }
        else { desiredDetailsColumns = defaults }
        projectDetailsColumns()
    }

    func editDetailsColumn(_ id: DetailsColumn, visible: Bool) {
        detailsColumnsAreExplicit = true
        desiredDetailsColumns[id.rawValue] = visible
        projectDetailsColumns()
    }

    func invalidateDetailsSizing() {
        sizingRevision = UUID()
        detailsFitTask?.cancel()
        detailsFitTask = nil
        cancelAutomaticDetailsFit()
    }

    func setAutomaticallyFitsDetailsColumns(_ enabled: Bool) {
        guard automaticallyFitsDetailsColumns != enabled else { return }
        automaticallyFitsDetailsColumns = enabled
        if enabled { scheduleAutomaticDetailsFit() }
        else { cancelAutomaticDetailsFit() }
    }

    func revokeAutomaticDetailsFitListing() {
        automaticListingAccepted = false
        cancelAutomaticDetailsFit()
    }

    func acceptAutomaticDetailsFitListing() {
        automaticListingAccepted = true
    }

    func cancelAutomaticDetailsFit() {
        automaticFitIdentity = UUID()
        detailsAutoFit.cancel()
        automaticDetailsFitTask?.cancel()
        automaticDetailsFitTask = nil
    }

    func scheduleAutomaticDetailsFit(yield: @escaping @MainActor () async -> Void = { await Task.yield() }) {
        cancelAutomaticDetailsFit()
        guard automaticallyFitsDetailsColumns, automaticListingAccepted, headerTracking == nil,
              viewMode == .details, !showingHome, !isSuspended, !entries.isEmpty,
              let folder = acceptedColumnFolder, directoryURL?.standardizedFileURL == folder,
              let origin = detailsWidthEditContext?(), origin.isCurrent() else { return }
        let token = automaticFitIdentity
        let revision = sizingRevision
        let context = DetailsWidthEditContext(isCurrent: { [weak self] in
            guard let self else { return false }
            return self.automaticallyFitsDetailsColumns && self.automaticListingAccepted
                && self.automaticFitIdentity == token && self.sizingRevision == revision
                && self.acceptedColumnFolder == folder && self.directoryURL?.standardizedFileURL == folder
                && !self.showingHome && !self.isSuspended && origin.isCurrent()
        }, save: origin.save)
        detailsAutoFit.schedule { [weak self] in
            guard let self, context.isCurrent(),
                  let snapshot = self.captureDetailsFit(columns: DetailsSizingColumn.allCases, context: context) else { return }
            self.automaticDetailsFitTask = Task { [weak self] in
                await self?.fitDetailsColumns(snapshot, yield: yield)
                if self?.automaticFitIdentity == token { self?.automaticDetailsFitTask = nil }
            }
        }
    }

    isolated deinit {
        dateTimer?.invalidate()
        for observer in dateWindowObservers { NotificationCenter.default.removeObserver(observer) }
        if let commitViewportObserver { NotificationCenter.default.removeObserver(commitViewportObserver) }
        gitCommitDetails.stop()
        if let cutObservation { cutClipboard?.removeSourceObserver(cutObservation) }
        detailsAutoFit.cancel()
        automaticDetailsFitTask?.cancel()
        detailsFitTask?.cancel()
    }

    func acceptDetailsWidths(_ widths: [String: CGFloat], defaults: [String: CGFloat] = DetailsSizingColumn.defaults) {
        invalidateDetailsSizing()
        let overrides = DetailsSizingColumn.validated(widths)
        explicitDetailsWidthIDs = Set(overrides.keys)
        desiredDetailsWidths = DetailsSizingColumn.defaults.merging(DetailsSizingColumn.validated(defaults)) { _, width in width }
            .merging(overrides) { _, width in width }
        projectDetailsWidths()
    }

    func updateInheritedDetailsWidths(_ defaults: [String: CGFloat]) {
        let inherited = DetailsSizingColumn.defaults.merging(DetailsSizingColumn.validated(defaults)) { _, width in width }
        let resolved = desiredDetailsWidths.merging(inherited.filter { !explicitDetailsWidthIDs.contains($0.key) }) { _, width in width }
        applyInheritedDetailsWidths(resolved)
    }

    private func applyInheritedDetailsWidths(_ widths: [String: CGFloat]) {
        // A drag is explicit before mouse-up, but persistence still waits for the captured origin guard.
        let trackingID = headerTracking?.candidate?.rawValue
        let changed = Set(widths.keys.filter { $0 != trackingID && widths[$0] != desiredDetailsWidths[$0] })
        guard !changed.isEmpty else { return }
        for key in changed {
            desiredDetailsWidths[key] = widths[key]
            detailsWidthRevisions[key] = UUID()
        }
        projectDetailsWidths(columns: changed)
    }

    private func projectDetailsWidths(columns: Set<String>? = nil) {
        guard isViewLoaded else { return }
        widthSuppression += 1
        defer { widthSuppression -= 1 }
        let reduced = [.gallery, .list, .columns].contains(viewMode)
        table.columnAutoresizingStyle = reduced ? .uniformColumnAutoresizingStyle : .noColumnAutoresizing
        for column in table.tableColumns {
            guard let id = DetailsSizingColumn(rawValue: column.identifier.rawValue) else { continue }
            if let columns, !columns.contains(id.rawValue) { continue }
            column.maxWidth = reduced && id == .name ? .greatestFiniteMagnitude : id.maximum
            column.resizingMask = reduced ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            if !reduced { column.width = desiredDetailsWidths[id.rawValue] ?? id.defaultWidth }
        }
        projectReducedNameWidth()
    }

    private func projectReducedNameWidth() {
        guard isViewLoaded, [.gallery, .list, .columns].contains(viewMode),
              let column = table.tableColumn(withIdentifier: .init("name")) else { return }
        widthSuppression += 1
        defer { widthSuppression -= 1 }
        column.width = max(DetailsSizingColumn.name.minimum, tableScroll.contentSize.width)
    }

    func beginDetailsHeaderTracking() {
        headerTracking = nil
        guard widthSuppression == 0, viewMode == .details,
              let context = detailsWidthEditContext?(), context.isCurrent() else { return }
        invalidateDetailsSizing()
        headerTracking = (context, sizingRevision, nil, nil)
    }

    func recordDetailsResize(notifiedID: String, resizedID: String?, oldWidth: CGFloat) {
        guard widthSuppression == 0, viewMode == .details,
              let tracking = headerTracking, tracking.revision == sizingRevision,
              tracking.context.isCurrent(), notifiedID == resizedID,
              let id = DetailsSizingColumn(rawValue: notifiedID), oldWidth.isFinite,
              let column = table.tableColumn(withIdentifier: .init(notifiedID)), !column.isHidden else { return }
        headerTracking?.candidate = id
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        guard notification.object as? NSTableView === table,
              let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
              let oldWidth = notification.userInfo?["NSOldWidth"] as? NSNumber,
              let header = detailsHeader else { return }
        let index = header.resizedColumn
        let resizedID = table.tableColumns.indices.contains(index) ? table.tableColumns[index].identifier.rawValue : nil
        recordDetailsResize(notifiedID: column.identifier.rawValue, resizedID: resizedID, oldWidth: CGFloat(oldWidth.doubleValue))
    }

    func endDetailsHeaderTracking() {
        guard let tracking = headerTracking else { return }
        headerTracking = nil
        guard tracking.revision == sizingRevision, tracking.context.isCurrent(), viewMode == .details else { return }
        if let fit = tracking.fit {
            startDetailsFit(columns: [fit], context: tracking.context)
        } else if let id = tracking.candidate,
                  let column = table.tableColumn(withIdentifier: .init(id.rawValue)), !column.isHidden {
            commitDetailsWidths([id.rawValue: column.width], context: tracking.context)
        }
    }

    func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
        guard table.tableColumns.indices.contains(column) else { return 0 }
        let nativeColumn = table.tableColumns[column]
        if viewMode == .details, let id = DetailsSizingColumn(rawValue: nativeColumn.identifier.rawValue),
           let tracking = headerTracking, tracking.context.isCurrent(), !nativeColumn.isHidden {
            headerTracking?.fit = id
        }
        // AppKit requires a synchronous answer. Keep geometry until bounded measurement starts after tracking.
        return nativeColumn.width
    }

    private func commitDetailsWidths(_ edits: [String: CGFloat], context: DetailsWidthEditContext) {
        guard viewMode == .details, context.isCurrent() else { return }
        let validated = DetailsSizingColumn.validated(edits)
        guard !validated.isEmpty else { return }
        invalidateDetailsSizing()
        desiredDetailsWidths.merge(validated) { _, new in new }
        explicitDetailsWidthIDs.formUnion(validated.keys)
        projectDetailsWidths()
        context.save(validated)
    }

    func detailsPresentation() -> DetailsCellPresentation {
        DetailsCellPresentation(font: .systemFont(ofSize: ExplorerSettingsValues(defaults: .standard).textSize),
                                hidesExtensions: UserDefaults.standard.bool(forKey: "hideExtensions"),
                                dateFormatter: dateSnapshot, gitStatuses: detailsGitStatuses, gitCommits: gitCommitDetails.strings,
                                iconSize: iconSize, rowHeight: table.rowHeight)
    }

    private func detailsHeaderWidth(_ column: NSTableColumn) -> CGFloat {
        let cell = column.headerCell
        let bounds = NSRect(x: 0, y: 0, width: DetailsSizingColumn(rawValue: column.identifier.rawValue)!.maximum,
                            height: max(1, detailsHeader?.bounds.height ?? 0))
        let title = cell.titleRect(forBounds: bounds)
        let indicator = cell.sortIndicatorRect(forBounds: bounds)
        let text = ceil((cell.stringValue as NSString).size(withAttributes: [.font: cell.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width)
        let insets = max(0, title.minX - bounds.minX) + max(0, bounds.maxX - title.maxX)
        let sort = column.sortDescriptorPrototype == nil || indicator.isEmpty ? 0 : max(0, bounds.maxX - indicator.minX)
        return max(cell.cellSize.width, text + insets + sort)
    }

    private func startDetailsFit(columns: [DetailsSizingColumn] = DetailsSizingColumn.allCases, context: DetailsWidthEditContext) {
        cancelAutomaticDetailsFit()
        detailsFitTask?.cancel()
        guard let snapshot = captureDetailsFit(columns: columns, context: context) else { return }
        detailsFitTask = Task { [weak self] in
            guard let self else { return }
            await self.fitDetailsColumns(snapshot, yield: { await Task.yield() })
        }
    }

    func fitDetailsColumns(columns: [DetailsSizingColumn] = DetailsSizingColumn.allCases,
                           context: DetailsWidthEditContext,
                           yield: @MainActor () async -> Void = { await Task.yield() }) async {
        cancelAutomaticDetailsFit()
        guard let snapshot = captureDetailsFit(columns: columns, context: context) else { return }
        await fitDetailsColumns(snapshot, yield: yield)
    }

    private func captureDetailsFit(columns: [DetailsSizingColumn], context: DetailsWidthEditContext) -> DetailsFitSnapshot? {
        guard context.isCurrent(), viewMode == .details, !entries.isEmpty,
              acceptedColumnFolder != nil, !showingHome, !isSuspended else { return nil }
        let commitText = gitCommitDetails.strings
        let visible = DetailsSizingColumn.allCases.filter { id in
            if let commit = DetailsColumn(rawValue: id.rawValue), commit.isCommit,
               !commitText.values.contains(where: { $0[commit] != nil }) { return false }
            return columns.contains(id) &&
            table.tableColumn(withIdentifier: .init(id.rawValue))?.isHidden == false && (id != .git || gitStatusColumnAvailable)
        }
        let headers = Dictionary(uniqueKeysWithValues: visible.map {
            ($0.rawValue, detailsHeaderWidth(table.tableColumn(withIdentifier: .init($0.rawValue))!))
        })
        return DetailsFitSnapshot(revision: sizingRevision, entries: entries, presentation: detailsPresentation(),
                                  columns: visible, headers: headers,
                                  widthRevisions: detailsWidthRevisions.filter { key, _ in visible.contains { $0.rawValue == key } }, context: context)
    }

    private func fitDetailsColumns(_ snapshot: DetailsFitSnapshot, yield: @MainActor () async -> Void) async {
        let presentation = snapshot.presentation
        let context = snapshot.context
        let isCurrent = { [weak self] in
            guard let self else { return false }
            return self.sizingRevision == snapshot.revision && self.viewMode == .details && context.isCurrent()
                && snapshot.widthRevisions.allSatisfy({ self.detailsWidthRevisions[$0.key] == $0.value })
                && NSFont.systemFont(ofSize: ExplorerSettingsValues(defaults: .standard).textSize) == presentation.font
                && self.table.rowHeight == presentation.rowHeight && self.iconSize == presentation.iconSize
                && UserDefaults.standard.bool(forKey: "hideExtensions") == presentation.hidesExtensions
        }
        guard let fitted = await DetailsColumnFit.measure(rowCount: snapshot.entries.count, columns: snapshot.columns, headers: snapshot.headers,
            isCurrent: isCurrent, width: { row, id in
                presentation.width(snapshot.entries[row], column: id)
            }, yield: yield), isCurrent(), !Task.isCancelled else { return }
        commitDetailsWidths(fitted, context: context)
    }

    private func projectDetailsColumns(rescheduleAutomaticFit: Bool = true, commitUpdate: Bool = true) {
        invalidateDetailsSizing()
        guard isViewLoaded else { return }
        widthSuppression += 1
        defer { widthSuppression -= 1 }
        let reduced = [.gallery, .list, .columns].contains(viewMode)
        for column in table.tableColumns {
            let id = column.identifier.rawValue
            column.isHidden = id != "name" && (reduced || desiredDetailsColumns[id] != true || (id == "git" && !gitStatusColumnAvailable) || (id == "path" && !pathColumnAvailable) || (DetailsColumn(rawValue: id)?.isCommit == true && !commitColumnsAvailable))
        }
        projectDetailsWidths()
        if commitUpdate { updateCommitViewport(); reloadCommitCells() }
        if rescheduleAutomaticFit { scheduleAutomaticDetailsFit() }
    }

    func makeDetailsColumnMenu(isCurrent: @escaping () -> Bool,
                               change: @escaping (DetailsColumn, Bool) -> Void,
                               setDefault: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, state: NSControl.StateValue = .off, run: @escaping () -> Void) {
            let action = DetailsColumnAction { if isCurrent() { run() } }
            let item = NSMenuItem(title: title, action: #selector(DetailsColumnAction.invoke(_:)), keyEquivalent: "")
            item.state = state
            item.target = action
            item.representedObject = action
            menu.addItem(item)
        }
        for id in DetailsColumn.allCases where (id != .git || gitStatusColumnAvailable) && (id != .path || pathColumnAvailable) && (!id.isCommit || commitColumnsAvailable) {
            guard let column = table.tableColumn(withIdentifier: .init(id.rawValue)) else { continue }
            let visible = desiredDetailsColumns[id.rawValue] == true
            add(column.title, state: visible ? .on : .off) { [weak self] in
                guard (id != .git || self?.gitStatusColumnAvailable == true), (id != .path || self?.pathColumnAvailable == true), (!id.isCommit || self?.commitColumnsAvailable == true) else { return }
                change(id, !visible)
            }
        }
        menu.addItem(.separator())
        if viewMode == .details, acceptedColumnFolder != nil, !entries.isEmpty {
            add("All Columns to Fit") { [weak self] in
                guard let self, let context = self.detailsWidthEditContext?() else { return }
                self.startDetailsFit(context: context)
            }
        }
        add("Set Current Columns as Default", run: setDefault)
        return menu
    }

    private func applyViewMode(previous: ViewMode) {
        let hadFocus = view.window?.firstResponder === table || view.window?.firstResponder === collection
        projectDetailsColumns()
        columnSelection = nil
        if viewMode != .gallery { galleryPreview.removeFromSuperview() }
        if viewMode == .columns {
            tableScroll.removeFromSuperview()
            tableScroll.translatesAutoresizingMaskIntoConstraints = false
            columnsStack.addArrangedSubview(tableScroll)
            let fillHeight = tableScroll.heightAnchor.constraint(equalTo: columnsStack.heightAnchor)
            // The stack has zero height until its scroll view completes initial layout.
            fillHeight.priority = .init(999)
            currentColumnConstraints = [tableScroll.widthAnchor.constraint(equalToConstant: 280),
                                        fillHeight]
            NSLayoutConstraint.activate(currentColumnConstraints)
        } else if tableScroll.superview === columnsStack {
            NSLayoutConstraint.deactivate(currentColumnConstraints)
            currentColumnConstraints = []
            columnsStack.removeArrangedSubview(tableScroll)
            tableScroll.removeFromSuperview()
            tableScroll.translatesAutoresizingMaskIntoConstraints = true
            gallerySplit.insertArrangedSubview(tableScroll, at: 0)
        }
        if viewMode == .gallery, galleryPreview.superview !== gallerySplit {
            gallerySplit.addArrangedSubview(galleryPreview)
        }
        table.headerView = [.list, .columns].contains(viewMode) ? nil : detailsHeader
        columnsScroll.isHidden = showingHome || viewMode != .columns
        gallerySplit.isHidden = showingHome || usesCollection || viewMode == .columns
        iconScroll.isHidden = showingHome || !usesCollection
        galleryPreview.isHidden = showingHome || viewMode != .gallery
        gallerySplit.adjustSubviews()
        tableScroll.contentView.scroll(to: .zero)
        tableScroll.reflectScrolledClipView(tableScroll.contentView)
        if viewMode == .gallery {
            gallerySplit.setPosition(max(220, gallerySplit.bounds.width * 0.38), ofDividerAt: 0)
        }
        updateItemSize()
        updateColumnsGeometry()
        synchronizeSelection()
        if hadFocus, !showingHome { view.window?.makeFirstResponder(preferredFirstResponder) }
    }

    private func updateGalleryPreview() {
        if !isSuspended, viewMode == .gallery, !showingHome { galleryPreview.display(selected) }
        else { galleryPreview.clearPreview() }
        synchronizeDateClock()
    }

    func display(_ entries: [FileEntry], message text: String = "", directory: URL? = nil, listingToken: UUID? = nil, commitSearch: Bool? = nil, finished: Bool = true, requestedOptions: BrowseOptions? = nil, refresh: Bool = false) {
        if let listingToken, detailsTagRemovalRefresh?.listing == listingToken, !finished { return }
        guard !isSuspended else { return }
        let restoreFocus = showingHome && (view.window?.firstResponder as? NSView)?.isDescendant(of: home.view) == true
        let nextDirectory = directory ?? pendingDirectory ?? entries.first?.url.deletingLastPathComponent()
        // A context first presented by this token must keep streaming for the entire request.
        let sameContextRefresh = refresh && listingToken != nil && !showingHome
            && nextDirectory != nil && requestedOptions != nil
            && presentedListingContext?.token != listingToken
            && presentedListingContext?.folder == nextDirectory?.standardizedFileURL
            && acceptedColumnFolder == nextDirectory?.standardizedFileURL
            && presentedListingContext?.options == requestedOptions
        // Partial refresh batches are incomplete replacements of the accepted rows.
        if sameContextRefresh, !finished { return }
        let previousSelection = selected
        if viewMode == .columns, let nextDirectory, let current = directoryURL, current != nextDirectory {
            if nextDirectory.deletingLastPathComponent() == current {
                appendHistoryColumn(current)
            } else if let index = columnHistory.firstIndex(where: { $0.url == nextDirectory }) {
                removeHistoryColumns(from: index)
            } else { removeHistoryColumns(from: 0) }
        }
        // A snapshot belongs to the accepted listing folder, even within one repository.
        if directoryURL?.standardizedFileURL != nextDirectory?.standardizedFileURL {
            git = nil
            gitStatusFolder = nil
            detailsGitStatuses = [:]
        }
        directoryURL = nextDirectory
        pendingDirectory = nil
        columnSelection = nil
        showingHome = false
        sizeSlider.isHidden = false
        statusToActivity.isActive = false
        statusToSlider.isActive = true
        home.view.isHidden = true
        gallerySplit.isHidden = usesCollection || viewMode == .columns
        iconScroll.isHidden = !usesCollection
        columnsScroll.isHidden = viewMode != .columns
        galleryPreview.isHidden = viewMode != .gallery
        updatingSelection = true
        self.entries = entries
        if let nextDirectory, let requestedOptions, let listingToken {
            presentedListingContext = (nextDirectory.standardizedFileURL, requestedOptions, listingToken)
        } else { presentedListingContext = nil }
        let folderChanged = commitListingFolder.map(GitCommitDetails.key) != nextDirectory.map(GitCommitDetails.key)
        let searchContext = commitSearch ?? acceptedSearchResults
        let token = listingToken ?? (folderChanged || commitListingSearch != searchContext ? UUID() : commitListingToken ?? UUID())
        commitListingToken = token
        commitListingFolder = nextDirectory
        commitListingSearch = searchContext
        gitCommitDetails.accept(folder: nextDirectory, search: commitListingSearch, generation: token)
        refreshDateLabels()
        rebuildIconSections()
        selectedIDs.formIntersection(Set(entries.map(\.id)))
        table.reloadData()
        projectDetailsColumns(rescheduleAutomaticFit: false, commitUpdate: false)
        updateCommitViewport()
        collection.reloadData()
        synchronizeSelection()
        updatingSelection = false
        message.stringValue = text
        message.isHidden = text.isEmpty
        // Unchanged selections retain their presentation; changed or missing entries still notify.
        let tagRefresh = detailsTagRemovalRefresh?.listing == token
        let listingRefresh = tagRefresh || sameContextRefresh
        let retainedSelection = tagRefresh ? detailsTagRemovalRefresh?.selection : previousSelection
        if !listingRefresh || selected != retainedSelection {
            let previousDelivery = isDeliveringListingRefresh
            isDeliveringListingRefresh = listingRefresh
            defer { isDeliveringListingRefresh = previousDelivery }
            selectionChanged?(selected)
        } else {
            tagActivationChanged?()
        }
        if viewMode == .columns {
            view.layoutSubtreeIfNeeded()
            updateColumnsGeometry(scrollToEnd: true)
        }
        if restoreFocus { view.window?.makeFirstResponder(preferredFirstResponder) }
        scheduleAutomaticDetailsFit()
        synchronizeDateClock()
    }
    func updateGit(_ snapshot: GitSnapshot?) {
        let wasFitting = detailsAutoFit.isPending || automaticDetailsFitTask != nil
        let snapshotChanged = git?.root != snapshot?.root || git?.changes != snapshot?.changes
        let previousStatuses = detailsGitStatuses
        git = snapshot
        gitStatusFolder = snapshot == nil ? nil : directoryURL?.standardizedFileURL
        // An unchanged snapshot can resolve the same symlink path to a different target.
        detailsGitStatuses = [:]
        cacheDetailsGitStatuses()
        let changed = snapshotChanged || previousStatuses != detailsGitStatuses
        if changed { invalidateDetailsSizing() }
        guard isViewLoaded else { return }
        if changed { projectDetailsColumns(rescheduleAutomaticFit: false) }
        if changed, !showingHome {
            if let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "git" }) { table.reloadData(forRowIndexes: IndexSet(entries.indices), columnIndexes: IndexSet(integer: column)) }
            collection.reloadData()
            synchronizeSelection()
        }
        if changed, desiredDetailsColumns["git"] == true || wasFitting { scheduleAutomaticDetailsFit() }
    }

    private func cacheDetailsGitStatuses() {
        // Resolve physical paths only at cache boundaries; rendering and fitting share these values.
        guard let git else { detailsGitStatuses = [:]; return }
        var statuses: [String: GitItemStatus] = [:]
        for entry in entries {
            let path = entry.url.path
            statuses[path] = statuses[path] ?? detailsGitStatuses[path] ?? git.itemStatus(for: entry.url)
        }
        detailsGitStatuses = statuses
    }

    func refreshLabels(application: ExplorerApp) {
        refreshDateLabels()
        invalidateDetailsSizing()
        guard isViewLoaded else { return }
        table.reloadData()
        collection.reloadData()
        synchronizeSelection()
        home.refreshLabels()
        scheduleAutomaticDetailsFit()
    }

    func displayHome(application: ExplorerApp) {
        stopDateClock()
        gitCommitDetails.stop()
        revokeAutomaticDetailsFitListing()
        guard !isSuspended else { return }
        let responder = view.window?.firstResponder as? NSView
        let restoreFocus = responder === table || responder === collection || responder?.isDescendant(of: columnsStack) == true
        showingHome = true
        presentedListingContext = nil
        git = nil
        gitStatusFolder = nil
        detailsGitStatuses = [:]
        projectDetailsColumns()
        sizeSlider.isHidden = true
        statusToSlider.isActive = false
        statusToActivity.isActive = true
        updatingSelection = true
        entries = []
        selectedIDs = []
        columnSelection = nil
        rebuildIconSections()
        table.reloadData()
        collection.reloadData()
        synchronizeSelection()
        updatingSelection = false
        gallerySplit.isHidden = true
        iconScroll.isHidden = true
        columnsScroll.isHidden = true
        removeHistoryColumns(from: 0)
        galleryPreview.clearPreview()
        message.isHidden = true
        home.view.isHidden = false
        home.update(application: application)
        if restoreFocus { view.window?.makeFirstResponder(home.preferredFirstResponder) }
    }

    func select(urls: [URL]) {
        selectedIDs = Set(entries.filter { urls.contains($0.url) }.map(\.id))
        synchronizeSelection()
        selectionChanged?(selected)
    }

    private func synchronizeSelection() {
        let wasUpdating = updatingSelection
        updatingSelection = true
        defer { updatingSelection = wasUpdating }
        let indexes = IndexSet(entries.indices.filter { selectedIDs.contains(entries[$0].id) })
        table.selectRowIndexes(indexes, byExtendingSelection: false)
        collection.selectionIndexPaths = Set(iconSections.enumerated().flatMap { section, group in
            group.indexes.enumerated().compactMap { item, index in
                indexes.contains(index) ? IndexPath(item: item, section: section) : nil
            }
        })
        refreshCutPresentation()
        updateGalleryPreview()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let controller = view.window?.windowController as? ExplorerWindow else { return }
        let contents = controller.fileContextMenu(origin: self)
        for item in contents.items { contents.removeItem(item); menu.addItem(item) }
    }
    @objc private func openSelection(_ sender: Any?) {
        if let first = selected.first {
            if first.canBrowse { pendingDirectory = first.url }
            open?(first)
        }
    }

    private func removeHistoryColumns(from index: Int) {
        for item in columnHistory.dropFirst(index) {
            columnsStack.removeArrangedSubview(item.browser.view)
            item.browser.view.removeFromSuperview()
            item.browser.removeFromParent()
        }
        columnHistory.removeSubrange(index...)
    }
    private func updateColumnsGeometry(scrollToEnd: Bool = false) {
        guard viewMode == .columns, columnsScroll.contentSize.height > 0 else { return }
        let width = CGFloat(columnHistory.count + 1) * 281 - 1
        let frame = NSRect(x: 0, y: 0, width: width, height: columnsScroll.contentSize.height)
        if columnsStack.frame != frame { columnsStack.frame = frame }
        columnsStack.layoutSubtreeIfNeeded()
        let maximum = max(0, width - columnsScroll.contentSize.width)
        let x = scrollToEnd ? maximum : min(maximum, max(0, columnsScroll.contentView.bounds.minX))
        columnsScroll.contentView.scroll(to: NSPoint(x: x, y: 0))
        columnsScroll.reflectScrolledClipView(columnsScroll.contentView)
    }

    private func appendHistoryColumn(_ url: URL) {
        let column = FileBrowser()
        if let cutClipboard { column.observeCutSources(cutClipboard) }
        addChild(column)
        _ = column.view
        column.viewMode = .list
        column.iconSize = iconSize
        column.display(entries, directory: url)
        column.select(urls: selected.map(\.url))
        column.status.isHidden = true
        column.activity.isHidden = true
        column.sizeSlider.isHidden = true
        column.table.rename = table.rename
        column.table.preview = table.preview
        column.open = { [weak self] entry in
            self?.pendingDirectory = entry.canBrowse ? entry.url : nil
            self?.open?(entry)
        }
        column.selectionChanged = { [weak self, weak column] selection in
            guard let self else { return }
            self.columnSelection = selection
            self.selectionChanged?(selection)
            if column?.preparingContext != true, selection.count == 1, let entry = selection.first, entry.canBrowse {
                self.pendingDirectory = entry.url
                self.open?(entry)
            }
        }
        column.receiveDrop = { [weak self] urls, target, flags, operation in
            self?.receiveDrop?(urls, target ?? url, flags, operation) ?? false
        }
        column.springOpen = { [weak self] in self?.springOpen?($0) }
        columnsStack.insertArrangedSubview(column.view, at: columnHistory.count)
        column.view.widthAnchor.constraint(equalToConstant: 280).isActive = true
        column.view.heightAnchor.constraint(equalTo: columnsStack.heightAnchor).isActive = true
        columnHistory.append((url, column))
    }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        guard entries.indices.contains(row),
              let column = tableView.tableColumns.firstIndex(where: { $0.identifier.rawValue == "name" }),
              let cell = rowView.view(atColumn: column) as? FileCell else { return }
        cell.isCutSource = cutSourceURLs.contains(entries[row].url.standardizedFileURL)
    }

    private func bindDetailsTagCell(_ cell: DetailsTagCell, row: Int) {
        let entry = entries[row]
        let presentation = detailsPresentation()
        cell.configure(tags: entry.tags, font: presentation.font, rowHeight: presentation.rowHeight)
        if !showingHome, !isSuspended, !acceptedSearchResults,
           let folder = acceptedColumnFolder, folder == directoryURL?.standardizedFileURL,
           let epoch = detailsTagActionEpoch, let token = commitListingToken, let activate = captureDetailsTagActivation?(folder, token) {
            let identity = detailsTagEntriesIdentity
            cell.bindActivation { [weak self, weak cell] tag in
                guard let self, let cell, cell.isDescendant(of: self.table),
                      !self.isSuspended, !self.showingHome, !self.acceptedSearchResults,
                      self.detailsTagActionEpoch == epoch, self.detailsTagEntriesIdentity == identity, self.commitListingToken == token,
                      self.acceptedColumnFolder == folder, self.directoryURL?.standardizedFileURL == folder,
                      self.entries.indices.contains(row), self.entries[row] == entry,
                      entry.tags.contains(tag) else { return }
                activate(tag)
            }
        }
        if !showingHome, !isSuspended, !acceptedSearchResults,
           let folder = acceptedColumnFolder, folder == directoryURL?.standardizedFileURL,
           let epoch = detailsTagActionEpoch, let token = commitListingToken, let remove = captureDetailsTagRemoval?(folder, token) {
            let identity = detailsTagEntriesIdentity
            cell.bindRemoval(fileName: entry.name) { [weak self, weak cell] tag, bindingIsCurrent in
                let isCurrent: @MainActor () -> Bool = { [weak self, weak cell] in
                    guard let self, let cell, bindingIsCurrent(), cell.isDescendant(of: self.table),
                          cell.window != nil, self.table.row(for: cell) == row,
                          !self.isSuspended, !self.showingHome, !self.acceptedSearchResults,
                          self.detailsTagActionEpoch == epoch, self.detailsTagEntriesIdentity == identity, self.commitListingToken == token,
                          self.acceptedColumnFolder == folder, self.directoryURL?.standardizedFileURL == folder,
                          self.entries.indices.contains(row), self.entries[row] == entry,
                          entry.tags.contains(tag) else { return false }
                    return true
                }
                guard isCurrent() else { return }
                remove(DetailsTagRemovalRequest(entry: entry, tag: tag, isCurrent: isCurrent))
            }
        }
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        // Column visibility changes can request an orphaned row during snapshot replacement.
        guard entries.indices.contains(row) else { return nil }
        let entry = entries[row]
        let field = column!.identifier.rawValue
        let presentation = detailsPresentation()
        if field == "tags" {
            let cell = DetailsTagCell()
            bindDetailsTagCell(cell, row: row)
            return cell
        }
        let text = presentation.text(entry, column: DetailsSizingColumn(rawValue: field)!)
        let cell = FileCell()
        cell.metadata = field != "name"
        let label = NSTextField(labelWithString: text)
        if field == "created" { label.setAccessibilityLabel("Date Created") }
        if field == "path" { label.setAccessibilityLabel(text) }
        label.lineBreakMode = .byTruncatingMiddle
        label.font = presentation.font
        if field != "name" { label.textColor = .secondaryLabelColor }
        if field == "size" { label.alignment = .right }
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        if let id = DetailsColumn(rawValue: field), id.isCommit {
            cell.toolTip = gitCommitDetails.cell(for: entry.url, column: id).tooltip
            label.setAccessibilityLabel(column!.title)
        } else { cell.toolTip = field == "name" ? entry.name : text }
        if field == "name" {
            let image = FileThumbnail()
            image.display(entry, size: min(iconSize * 0.5, table.rowHeight - 4))
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8), image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: min(iconSize * 0.5, table.rowHeight - 4)), image.heightAnchor.constraint(equalToConstant: min(iconSize * 0.5, table.rowHeight - 4)),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8)
            ])
        } else { label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8).isActive = true }
        NSLayoutConstraint.activate([label.centerYAnchor.constraint(equalTo: cell.centerYAnchor), label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8)])
        if field == "git" { cell.configureGitStatus(presentation.gitStatuses[entry.url.path] ?? .clean) }
        cell.isCutSource = field == "name" && cutSourceURLs.contains(entry.url.standardizedFileURL)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !usesCollection, !updatingSelection else { return }
        columnSelection = nil
        selectedIDs = Set(table.selectedRowIndexes.map { entries[$0].id })
        updateGalleryPreview()
        selectionChanged?(selected)
        if viewMode == .columns, !preparingContext, selected.count == 1, let entry = selected.first, entry.canBrowse {
            pendingDirectory = entry.url
            open?(entry)
        }
    }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        if let descriptor = table.sortDescriptors.first, let field = SortField(rawValue: descriptor.key ?? "") { sortChanged?(field, descriptor.ascending) }
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { entries[row].url as NSURL }
    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        if row >= 0, row < entries.count, entries[row].canBrowse { tableView.setDropRow(row, dropOperation: .on); springLoad(entries[row].url) }
        else { tableView.setDropRow(-1, dropOperation: .on); springLoad(nil) }
        return info.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        springLoad(nil)
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let target = row >= 0 && row < entries.count && entries[row].canBrowse ? entries[row].url : nil
        return receiveDrop?(urls, target, NSEvent.modifierFlags, info.draggingSourceOperationMask) ?? false
    }

    private func reloadGrouping() {
        guard isViewLoaded else { return }
        updatingSelection = true
        rebuildIconSections()
        collection.reloadData()
        synchronizeSelection()
        updatingSelection = false
    }

    private func rebuildIconSections() {
        iconSections = iconGrouping.sections(in: entries, direction: groupDirection, dateUnit: groupDateUnit)
        if let layout = collection.collectionViewLayout as? GroupHeaderFlowLayout {
            layout.wrapsPathHeaders = iconGrouping == .folderPath
            layout.headerReferenceSize = iconGrouping == .none ? .zero : NSSize(width: 1, height: iconGrouping == .folderPath ? 48 : 32)
        }
    }

    private func entryIndex(at indexPath: IndexPath) -> Int? {
        guard iconSections.indices.contains(indexPath.section), iconSections[indexPath.section].indexes.indices.contains(indexPath.item) else { return nil }
        return iconSections[indexPath.section].indexes[indexPath.item]
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> NSSize {
        let layout = collectionViewLayout as! NSCollectionViewFlowLayout
        let available = max(1, collectionView.bounds.width - layout.sectionInset.left - layout.sectionInset.right)
        return NSSize(width: viewMode == .list ? available : min(layout.itemSize.width, available), height: layout.itemSize.height)
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { iconSections.count }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { iconSections[section].indexes.count }
    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> NSSize {
        guard iconGrouping != .none else { return .zero }
        let width = max(1, collectionView.bounds.width)
        guard iconGrouping == .folderPath else { return NSSize(width: width, height: 32) }
        let group = iconSections[section]
        groupHeaderSizing.configure(title: group.title, count: group.indexes.count, subtitle: group.subtitle)
        return NSSize(width: width, height: groupHeaderSizing.requiredHeight(forWidth: width))
    }
    func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> NSView {
        let header = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: .init("FileGroupHeader"), for: indexPath) as! FileGroupHeader
        let section = iconSections[indexPath.section]
        header.configure(title: section.title, count: section.indexes.count, subtitle: section.subtitle)
        return header
    }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: .init(viewMode == .list ? "FileListItem" : viewMode == .tiles ? "FileTile" : "FileIcon"), for: indexPath)
        let entry = entries[iconSections[indexPath.section].indexes[indexPath.item]]
        item.textField?.stringValue = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        (item as? FileIcon)?.configure(entry, size: iconSize)
        (item as? FileTile)?.configure(entry, size: iconSize)
        (item as? FileListItem)?.configure(entry, size: min(iconSize * 0.5, table.rowHeight - 4))
        CutPresentation.apply(item, cut: cutSourceURLs.contains(entry.url.standardizedFileURL))
        item.view.setAccessibilityLabel(entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions")))
        item.view.toolTip = ([entry.name] + entry.tags.map(\.name) + [detailsGitStatuses[entry.url.path]?.title ?? ""]).filter { !$0.isEmpty }.joined(separator: "\n")
        return item
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { updateIconSelection() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { updateIconSelection() }
    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        guard let index = entryIndex(at: indexPath) else { return }
        CutPresentation.apply(item, cut: cutSourceURLs.contains(entries[index].url.standardizedFileURL))
    }
    private func updateIconSelection() {
        guard usesCollection, !updatingSelection else { return }
        defer { refreshCutPresentation() }
        columnSelection = nil
        selectedIDs = Set(collection.selectionIndexPaths.compactMap { entryIndex(at: $0).map { entries[$0].id } })
        selectionChanged?(selected)
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        entryIndex(at: indexPath).map { entries[$0].url as NSURL }
    }
    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: any NSDraggingInfo,
                        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let path = proposedIndexPath.pointee
        let index = entryIndex(at: IndexPath(item: path.item, section: path.section))
        if let index, entries[index].canBrowse { dropOperation.pointee = .on; springLoad(entries[index].url) }
        else { dropOperation.pointee = .before; springLoad(nil) }
        return draggingInfo.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: any NSDraggingInfo, indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        springLoad(nil)
        guard let urls = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let index = entryIndex(at: indexPath)
        let target = index.flatMap { dropOperation == .on && entries[$0].canBrowse ? entries[$0].url : nil }
        return receiveDrop?(urls, target, NSEvent.modifierFlags, draggingInfo.draggingSourceOperationMask) ?? false
    }
    private func springLoad(_ folder: URL?) {
        guard springFolder != folder else { return }
        springTask?.cancel()
        springFolder = folder
        guard let folder else { return }
        springTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(750))
                guard let self, self.springFolder == folder else { return }
                self.springOpen?(folder)
            } catch is CancellationError { return }
            catch { (self?.view.window?.windowController as? ExplorerWindow)?.showError(error) }
        }
    }
}
