// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class ModernShellPage: BaseShellPage, NSTextFieldDelegate {
    private let appearanceSettings = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private let general = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    private let resources = Ioc.default.getRequiredService(IResourcesService.self)
    private let statusBar = StatusBar()
    private let searchHeader = NSTextField(labelWithString: "")
    private let filterTextBox = NSTextField()
    private let filterHeader = NSStackView()
    private var changes: Set<AnyCancellable> = []

    override init(history: NavigationHistory<ShellViewModel.Location>, layouts: [String: LayoutTypes] = [:]) {
        super.init(history: history, layouts: layouts)
        wantsLayer = true
        // macOS: concentric with the window's 16 pt corner at the pane's 8 pt inset.
        layer?.cornerRadius = 8
        layer?.masksToBounds = true

        searchHeader.font = .systemFont(ofSize: 20, weight: .semibold)
        searchHeader.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        filterTextBox.placeholderString = "Filename".getLocalizedResource()
        filterTextBox.delegate = self
        filterTextBox.widthAnchor.constraint(equalToConstant: 180).isActive = true
        filterHeader.spacing = 12
        filterHeader.edgeInsets = NSEdgeInsets(top: 8, left: 26, bottom: 8, right: 12)
        filterHeader.addArrangedSubview(NSTextField(labelWithString: "FilteringFor".getLocalizedResource()))
        filterHeader.addArrangedSubview(filterTextBox)

        let searchRow = NSStackView(views: [searchHeader])
        searchRow.edgeInsets = NSEdgeInsets(top: 16, left: 26, bottom: 16, right: 16)
        let rows = NSStackView(views: [searchRow, filterHeader, itemDisplayFrame, statusBar])
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        for row in rows.arrangedSubviews { row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true }
        searchHeader.setContentHuggingPriority(.init(751), for: .vertical)
        filterHeader.setContentHuggingPriority(.init(751), for: .vertical)
        statusBar.setContentHuggingPriority(.init(751), for: .vertical)
        fill(with: rows, insets: .init(top: 1, left: 1, bottom: 1, right: 1))

        navigateContentFrame()
        propertyChanged.sink { [weak self] _ in self?.updateStatusBar() }.store(in: &changes)
        contentChanged.sink { [weak self, weak searchRow] in
            guard let self else { return }
            searchRow?.isHidden = pageType != .searchResults
            searchHeader.stringValue = shellViewModel.location.query.map("SearchResultsFor".getLocalizedFormatResource) ?? ""
            filterTextBox.stringValue = shellViewModel.filesAndFoldersFilter
            updateStatusBar()
        }.store(in: &changes)
        appearanceSettings.propertyChanged.sink { [weak self] _ in self?.updateStatusBar() }.store(in: &changes)
        general.propertyChanged.sink { [weak self] _ in self?.updateStatusBar() }.store(in: &changes)
        resources.resourcesChanged.sink { [weak self] in self?.needsDisplay = true }.store(in: &changes)
        searchRow.isHidden = pageType != .searchResults
        searchHeader.stringValue = shellViewModel.location.query.map("SearchResultsFor".getLocalizedFormatResource) ?? ""
        updateStatusBar()
    }

    override func draw(_ dirtyRect: NSRect) {
        // macOS: translucent file-area brush over Mica -> the native content background with a hairline separator, as
        // AppKit draws around inset content; the accent stroke still marks the active pane in dual-pane mode.
        let filePage = ![.home, .releaseNotes, .settings].contains(pageType)
        let hasBackgroundImage = (window as? MainWindow)?.mainPage.hasBackgroundImage == true
        // Keep file labels legible over user images while leaving native chrome on its system surfaces.
        let alpha: CGFloat = filePage && hasBackgroundImage ? 0.78 : 1
        NSColor.controlBackgroundColor.withAlphaComponent(alpha).setFill()
        bounds.fill(using: .sourceOver)
        let active = owner?.isMultiPaneActive == true && owner?.activePane === self
        // File area colours from the settings file tint the content background: the secondary one marks the inactive pane.
        let inactive = owner?.isMultiPaneActive == true && !active
        if let color = resources.customColor(for: inactive ? "App.Theme.FileArea.SecondaryBackgroundBrush" : "App.Theme.FileArea.BackgroundBrush") {
            color.setFill()
            bounds.fill(using: .sourceOver)
        }
        let width = active ? 1 : 1 / (window?.backingScaleFactor ?? 1)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: 8, yRadius: 8)
        path.lineWidth = width
        (active ? NSColor.controlAccentColor : .separatorColor).setStroke()
        path.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func updateStatusBar() {
        let filePage = ![.home, .releaseNotes, .settings].contains(pageType)
        statusBar.isHidden = !(appearanceSettings.showStatusBar && filePage && (owner?.isMultiPaneActive != true || owner?.activePane === self))
        let activeColumn = owner?.activePaneOrColumn as? ColumnShellPage
        let statusPage: BaseShellPage = activeColumn?.parentShellPageInstance === self ? activeColumn ?? self : self
        statusBar.update(from: statusPage, format: appearanceSettings.statusBarItemCountFormat)
        filterHeader.isHidden = !filePage || !general.showFilterHeader
        needsDisplay = true
    }

    override func focusFilterHeader() {
        if !filterHeader.isHidden { window?.makeFirstResponder(filterTextBox) }
    }

    func controlTextDidChange(_ notification: Notification) {
        shellViewModel.filesAndFoldersFilter = filterTextBox.stringValue
    }

    override func mouseDown(with event: NSEvent) {
        owner?.activate(self)
        window?.makeFirstResponder(self)
    }
}
