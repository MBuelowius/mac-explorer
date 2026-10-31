import AppKit
import ExplorerCore
import UniformTypeIdentifiers
import CoreFoundation

extension SortField {
    var title: String {
        switch self {
        case .name: "Name"
        case .modified: "Date Modified"
        case .created: "Date Created"
        case .size: "Size"
        case .kind: "Kind"
        case .tags: "Tags"
        case .path: "Full Path"
        }
    }
}

extension FileGrouping {
    // Before direction was persisted, date groups were newest first and other groups ascending.
    var legacyDirection: FileGroupDirection { self == .dateModified ? .descending : .ascending }

    var title: String {
        switch self {
        case .none: "None"
        case .kind: "Kind"
        case .dateModified: "Date Modified"
        case .dateCreated: "Date Created"
        case .name: "Name"
        case .size: "Size"
        case .tags: "Tag"
        case .folderPath: "Folder Path"
        }
    }
}

extension FileGroupDateUnit {
    var title: String {
        switch self {
        case .year: "Year"
        case .month: "Month"
        case .day: "Day"
        }
    }
}

struct ExplorerSettingsValues {
    let defaults: UserDefaults
    var theme: String { defaults.string(forKey: "explorerTheme") ?? "system" }
    var textSize: CGFloat { CGFloat(defaults.integer(forKey: "explorerTextSize").nonzero ?? 13) }
    var iconSize: CGFloat { CGFloat(defaults.integer(forKey: "explorerIconSize").nonzero ?? 48) }
    var compactRows: Bool { defaults.bool(forKey: "compactRows") }
    var openFoldersInTabs: Bool { defaults.object(forKey: "openFoldersInTabs") as? Bool ?? true }
    var switchToNewTab: Bool { defaults.object(forKey: "switchToNewTab") as? Bool ?? true }
    var newTabPlacement: String { defaults.string(forKey: "newTabPlacement") == "afterCurrent" ? "afterCurrent" : "end" }
    var alwaysOpenDualPane: Bool { defaults.bool(forKey: "alwaysOpenDualPane") }
    var showTabCloseButtons: Bool { defaults.object(forKey: "showTabCloseButtons") as? Bool ?? true }
    var confirmClosingMultipleTabs: Bool { defaults.object(forKey: "confirmClosingMultipleTabs") as? Bool ?? true }
    var showTabActions: Bool { defaults.object(forKey: "showTabActions") as? Bool ?? true }
    var rememberFolderLayout: Bool { defaults.bool(forKey: "rememberFolderLayout") }
    var automaticallyFitsDetailsColumns: Bool { defaults.bool(forKey: "automaticallyFitsDetailsColumns") }
    var defaultDetailsColumnWidths: [String: CGFloat] {
        DetailsSizingColumn.defaults.merging(DetailsSizingColumn.decode(defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey) ?? [:])) { _, width in width }
    }

    func promoteDetailsDefaults(visibility: [String: Bool], widths: [String: CGFloat], pathAvailable: Bool = false, commitAvailable: Bool = false, gitStatusAvailable: Bool = false) -> [String] {
        var changedKeys: [String] = []
        let previousVisibility = defaultDetailsColumns
        for id in DetailsColumn.allCases where (id != .git || gitStatusAvailable) && (id != .path || pathAvailable) && (!id.isCommit || commitAvailable) {
            let key = "column.\(id.rawValue)"
            let visible = visibility[id.rawValue] ?? id.defaultVisible
            if Self.columnBool(defaults.object(forKey: key)) != visible {
                defaults.set(visible, forKey: key)
                if previousVisibility[id.rawValue] != visible { changedKeys.append(key) }
            }
        }
        var saved = defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey) ?? [:]
        let previous = saved as NSDictionary
        for (key, width) in DetailsSizingColumn.validated(widths) where (key != "git" || gitStatusAvailable) && (key != "path" || pathAvailable) && (DetailsColumn(rawValue: key)?.isCommit != true || commitAvailable) && (key == "name" || visibility[key] == true) {
            saved[key] = Double(width)
        }
        if !previous.isEqual(to: saved) {
            defaults.set(saved, forKey: DetailsSizingColumn.defaultsKey)
            changedKeys.append(DetailsSizingColumn.defaultsKey)
        }
        return changedKeys
    }
    var defaultDetailsColumns: [String: Bool] {
        Dictionary(uniqueKeysWithValues: DetailsColumn.allCases.map {
            ($0.rawValue, Self.columnBool(defaults.object(forKey: "column.\($0.rawValue)")) ?? $0.defaultVisible)
        })
    }

    private static func columnBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    func detailsColumnOverride(for folder: URL) -> [String: Bool]? {
        guard rememberFolderLayout,
              let saved = defaults.dictionary(forKey: "folderLayouts")?[folder.standardizedFileURL.path] as? [String: Any],
              let columns = saved["detailsColumnVisibility"] as? [String: Any] else { return nil }
        return columns.reduce(into: [:]) { result, pair in
            if DetailsColumn(rawValue: pair.key) != nil, let value = Self.columnBool(pair.value) { result[pair.key] = value }
        }
    }

    func saveDetailsColumns(_ desired: [String: Bool], folder: URL) {
        guard rememberFolderLayout else { return }
        var folders = defaults.dictionary(forKey: "folderLayouts") ?? [:]
        let path = folder.standardizedFileURL.path
        var saved = folders[path] as? [String: Any] ?? [:]
        var columns = saved["detailsColumnVisibility"] as? [String: Any] ?? [:]
        for id in DetailsColumn.allCases { columns[id.rawValue] = desired[id.rawValue] ?? id.defaultVisible }
        saved["detailsColumnVisibility"] = columns
        folders[path] = saved
        defaults.set(folders, forKey: "folderLayouts")
    }

    func detailsColumnWidths(for folder: URL) -> [String: CGFloat] {
        guard rememberFolderLayout,
              let record = defaults.dictionary(forKey: "folderLayouts")?[folder.standardizedFileURL.path] as? [String: Any],
              let widths = record["detailsColumnWidths"] as? [String: Any] else { return [:] }
        return DetailsSizingColumn.decode(widths)
    }

    @MainActor func saveDetailsColumnWidths(_ edits: [String: CGFloat], folder: URL) {
        guard rememberFolderLayout else { return }
        var folders = defaults.dictionary(forKey: "folderLayouts") ?? [:]
        let path = folder.standardizedFileURL.path
        var record = folders[path] as? [String: Any] ?? [:]
        var widths = record["detailsColumnWidths"] as? [String: Any] ?? [:]
        var changed = false
        for (key, width) in edits {
            guard let id = DetailsSizingColumn(rawValue: key), let width = id.validated(width) else { continue }
            widths[key] = Double(width)
            changed = true
        }
        guard changed else { return }
        record["detailsColumnWidths"] = widths
        folders[path] = record
        defaults.set(folders, forKey: "folderLayouts")
    }

    func grouping(for folder: URL?, fallback: FileGrouping = .none) -> FileGrouping {
        let saved = rememberFolderLayout ? defaults.dictionary(forKey: "folderLayouts")?[folder?.standardizedFileURL.path ?? ""] as? [String: Any] : nil
        return FileGrouping(rawValue: saved?["group"] as? String ?? defaults.string(forKey: "defaultIconGrouping") ?? fallback.rawValue) ?? .none
    }
    func groupDirection(for folder: URL?, fallback: FileGroupDirection? = nil) -> FileGroupDirection {
        guard rememberFolderLayout,
              let saved = defaults.dictionary(forKey: "folderLayouts")?[folder?.standardizedFileURL.path ?? ""] as? [String: Any] else { return fallback ?? grouping(for: folder).legacyDirection }
        return FileGroupDirection(rawValue: saved["groupDirection"] as? String ?? "") ?? grouping(for: folder).legacyDirection
    }
    func groupDateUnit(for folder: URL?) -> FileGroupDateUnit {
        if rememberFolderLayout,
           let saved = defaults.dictionary(forKey: "folderLayouts")?[folder?.standardizedFileURL.path ?? ""] as? [String: Any] {
            return .restoring(saved["groupDateUnit"] as? String)
        }
        return .restoring(defaults.string(forKey: "defaultGroupDateUnit"))
    }
    var appearance: NSAppearance? {
        switch theme {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    @MainActor func applyAppearance() {
        NSApp.appearance = appearance
        for window in NSApp.windows { window.appearance = appearance }
    }

    @MainActor func apply(to controller: ExplorerWindow, includeLayout: Bool = true, changedKey key: String? = nil) {
        // A nil key applies the full snapshot; live edits must not restore unrelated pane state.
        if key == nil || key == "explorerTheme" { controller.window?.appearance = appearance }
        if key == nil || key == "explorerTextSize" || key == "compactRows" {
            controller.browser.table.rowHeight = max(compactRows ? 23 : 30, textSize + 10)
        }
        if key == nil || key == "explorerIconSize" { controller.browser.iconSize = iconSize }
        if includeLayout {
            let folder = controller.history.current?.standardizedFileURL.path
            let saved = rememberFolderLayout ? defaults.dictionary(forKey: "folderLayouts")?[folder ?? ""] as? [String: Any] : nil
            let restoreLayout = key == nil || key == "rememberFolderLayout"
            if restoreLayout || key == "defaultViewMode" {
                controller.browser.viewMode = FileBrowser.ViewMode(rawValue: saved?["view"] as? String ?? defaults.string(forKey: "defaultViewMode") ?? "details") ?? .details
            }
            if restoreLayout || key == "defaultIconGrouping" {
                controller.browser.iconGrouping = grouping(for: controller.history.current)
                controller.browser.groupDirection = groupDirection(for: controller.history.current)
            }
            if restoreLayout || key == "defaultGroupDateUnit" {
                controller.browser.groupDateUnit = groupDateUnit(for: controller.history.current)
                if let companion = controller.companion {
                    companion.browser.groupDateUnit = groupDateUnit(for: companion.location)
                }
            }
            if restoreLayout || key == "defaultSortField" {
                controller.options.sort = SortField(rawValue: saved?["sort"] as? String ?? defaults.string(forKey: "defaultSortField") ?? "name") ?? .name
            }
            if restoreLayout || key == "defaultSortAscending" {
                controller.options.ascending = saved?["ascending"] as? Bool ?? (defaults.object(forKey: "defaultSortAscending") as? Bool ?? true)
            }
            if key == nil || key == "foldersFirst" {
                controller.options.foldersFirst = defaults.object(forKey: "foldersFirst") as? Bool ?? true
            }
            if key == nil || key == "showHiddenFiles" { controller.options.showHidden = defaults.bool(forKey: "showHiddenFiles") }
            if key == nil || key == "showSidebar" {
                controller.splits.splitViewItems.first?.isCollapsed = !(defaults.object(forKey: "showSidebar") as? Bool ?? true)
            }
            if key == nil || key == "showDetailsPane" { controller.inspectorItem.isCollapsed = !defaults.bool(forKey: "showDetailsPane") }
        }
        for browser in [controller.browser, controller.companion?.browser].compactMap({ $0 }) {
            if key == nil || key == DateTimeFormat.preferenceKey {
                browser.setDateTimeFormat(DateTimeFormat(defaults: defaults))
            }
            if key == nil || key == "automaticallyFitsDetailsColumns" {
                browser.setAutomaticallyFitsDetailsColumns(automaticallyFitsDetailsColumns)
            }
            if key == "rememberFolderLayout", let folder = browser.acceptedColumnFolder {
                browser.acceptDetailsColumns(folder: folder, explicit: detailsColumnOverride(for: folder), defaults: defaultDetailsColumns)
                browser.acceptDetailsWidths(detailsColumnWidths(for: folder), defaults: defaultDetailsColumnWidths)
            } else if key == nil {
                browser.updateInheritedDetailsColumns(defaultDetailsColumns)
            } else if let key, key.hasPrefix("column."), let column = DetailsColumn(rawValue: String(key.dropFirst("column.".count))) {
                browser.updateInheritedDetailsColumns(defaultDetailsColumns, column: column)
            }
            if key == nil || key == DetailsSizingColumn.defaultsKey {
                browser.updateInheritedDetailsWidths(defaultDetailsColumnWidths)
            }
            if key == nil || key == "explorerTextSize" || key == "hideExtensions" || key == "compactRows" {
                browser.invalidateDetailsSizing()
                browser.scheduleAutomaticDetailsFit()
            }
        }
        if key == nil || key == "folderBackgrounds" {
            FolderAppearance.apply(to: controller.browser, folder: controller.history.current, defaults: defaults)
            if key != nil, let companion = controller.companion {
                FolderAppearance.apply(to: companion.browser, folder: companion.location, defaults: defaults)
            }
        }
        if key == nil || key == "explorerTextSize" {
            for browser in [controller.browser, controller.companion?.browser].compactMap({ $0 }) {
                applyTextSize(in: browser.table)
            }
        }
    }

    @MainActor func applyTextSize(in view: NSView) {
        if let cell = view as? DetailsTagCell, let geometry = cell.geometry {
            cell.configure(tags: geometry.tags, font: .systemFont(ofSize: textSize), rowHeight: geometry.rowHeight)
            return
        }
        if let text = view as? NSTextField { text.font = .systemFont(ofSize: textSize) }
        for child in view.subviews { applyTextSize(in: child) }
    }

    @MainActor func saveLayout(from controller: ExplorerWindow) {
        guard rememberFolderLayout, let path = controller.history.current?.standardizedFileURL.path else { return }
        var folders = defaults.dictionary(forKey: "folderLayouts") ?? [:]
        var saved = folders[path] as? [String: Any] ?? [:]
        saved.merge(["view": controller.browser.viewMode.rawValue, "group": controller.browser.iconGrouping.rawValue, "groupDirection": controller.browser.groupDirection.rawValue, "groupDateUnit": controller.browser.groupDateUnit.rawValue,
                     "sort": controller.options.sort.rawValue, "ascending": controller.options.ascending]) { _, current in current }
        folders[path] = saved
        defaults.set(folders, forKey: "folderLayouts")
    }

    @MainActor func saveGrouping(from browser: FileBrowser, folder: URL?) {
        guard rememberFolderLayout, let path = folder?.standardizedFileURL.path else { return }
        var folders = defaults.dictionary(forKey: "folderLayouts") ?? [:]
        var saved = folders[path] as? [String: Any] ?? [:]
        saved["group"] = browser.iconGrouping.rawValue
        saved["groupDirection"] = browser.groupDirection.rawValue
        saved["groupDateUnit"] = browser.groupDateUnit.rawValue
        saved["view"] = browser.viewMode.rawValue
        folders[path] = saved
        defaults.set(folders, forKey: "folderLayouts")
    }
}

private extension Int { var nonzero: Int? { self == 0 ? nil : self } }

@MainActor
private final class SettingsDocument: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class SettingsAction: NSObject {
    let run: (NSControl) -> Void
    init(_ run: @escaping (NSControl) -> Void) { self.run = run }
    @objc func invoke(_ sender: NSControl) { run(sender) }
}

@MainActor
final class ExplorerSettings: NSWindowController {
    private let defaults: UserDefaults
    private let currentFolder: () -> URL?
    private let didChange: (ExplorerSettingsValues, String) -> Void
    private var actions: [SettingsAction] = []
    private let startupPath = NSTextField(wrappingLabelWithString: "")
    private var startupPicker: NSPopUpButton!
    private var terminalPicker: NSPopUpButton!
    private var dateUnitPicker: NSPopUpButton!
    private let dateFormatSample = NSTextField(wrappingLabelWithString: "")
    private let dateRenderer = DateLabelRenderer()
    private var appearanceFolder: URL?
    private let folderLabel = NSTextField(wrappingLabelWithString: "")
    private let backgroundStatus = NSTextField(wrappingLabelWithString: "")
    private let backgroundColor = NSColorWell()
    private let backgroundOpacity = NSSlider(value: 35, minValue: 0, maxValue: 100, target: nil, action: nil)
    private var folderControls: [NSControl] = []
    private let terminalApps: [URL]
    var values: ExplorerSettingsValues { ExplorerSettingsValues(defaults: defaults) }

    init(defaults: UserDefaults = .standard, terminalApps: [URL], currentFolder: @escaping () -> URL?,
         didChange: @escaping (ExplorerSettingsValues, String) -> Void) {
        self.defaults = defaults
        self.currentFolder = currentFolder
        self.didChange = didChange
        self.terminalApps = terminalApps
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 590), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let tabs = NSTabView(frame: .zero)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        for (title, content) in [("General", general()), ("Tabs", tabsSettings()), ("Appearance", appearance()), ("Layout", layout()), ("Actions", shortcuts())] {
            let tab = NSTabViewItem(identifier: title)
            tab.label = title
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.drawsBackground = false
            let document = SettingsDocument()
            content.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(content)
            scroll.documentView = document
            document.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
                content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
                content.topAnchor.constraint(equalTo: document.topAnchor, constant: 24),
                content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
            ])
            tab.view = scroll
            tabs.addTabViewItem(tab)
        }
        let root = window.contentView!
        root.addSubview(tabs)
        NSLayoutConstraint.activate([tabs.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16), tabs.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16), tabs.topAnchor.constraint(equalTo: root.topAnchor, constant: 16), tabs.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)])
        values.applyAppearance()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func changed(_ key: String) {
        if key == DateTimeFormat.preferenceKey { updateDateFormatSample() }
        if key == "defaultIconGrouping" {
            dateUnitPicker.isEnabled = values.grouping(for: nil).isDate
        }
        values.applyAppearance()
        didChange(values, key)
    }
    private func bind(_ control: NSControl, _ action: @escaping (NSControl) -> Void) {
        let target = SettingsAction(action)
        actions.append(target)
        control.target = target
        control.action = #selector(SettingsAction.invoke(_:))
    }
    private func stack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        return stack
    }
    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: 13)
        return label
    }
    private func note(_ title: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: title)
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 12)
        return label
    }
    private func row(_ title: String, _ control: NSView) -> NSStackView {
        control.setAccessibilityLabel(title)
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 170).isActive = true
        return NSStackView(views: [label, control])
    }
    private func button(_ title: String, _ action: @escaping () -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        bind(button) { _ in action() }
        return button
    }
    private func toggle(_ title: String, key: String, fallback: Bool = false) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        let value = key.hasPrefix("column.") ? values.defaultDetailsColumns[String(key.dropFirst("column.".count))]
            : defaults.object(forKey: key) as? Bool
        button.state = (value ?? fallback) ? .on : .off
        bind(button) { [weak self] control in
            guard let self, let button = control as? NSButton else { return }
            self.defaults.set(button.state == .on, forKey: key)
            self.changed(key)
        }
        return button
    }
    private func choice(_ title: String, key: String, options: [(String, String)], fallback: String) -> NSView {
        row(title, choiceControl(key: key, options: options, fallback: fallback))
    }
    private func choiceControl(key: String, options: [(String, String)], fallback: String) -> NSPopUpButton {
        let popup = NSPopUpButton()
        for (label, value) in options { popup.addItem(withTitle: label); popup.lastItem?.representedObject = value }
        popup.selectItem(at: options.firstIndex { $0.1 == (defaults.string(forKey: key) ?? fallback) } ?? 0)
        bind(popup) { [weak self] control in
            guard let self, let value = (control as? NSPopUpButton)?.selectedItem?.representedObject as? String else { return }
            self.defaults.set(value, forKey: key)
            self.changed(key)
        }
        return popup
    }
    private func size(_ title: String, key: String, options: [Int], fallback: Int) -> NSView {
        let popup = NSPopUpButton()
        options.forEach { popup.addItem(withTitle: String($0)) }
        popup.selectItem(withTitle: String(defaults.integer(forKey: key).nonzero ?? fallback))
        bind(popup) { [weak self] control in
            guard let self, let title = (control as? NSPopUpButton)?.titleOfSelectedItem, let number = Int(title) else { return }
            self.defaults.set(number, forKey: key)
            self.changed(key)
        }
        return row(title, popup)
    }

    private func general() -> NSView {
        let datePicker = choiceControl(key: DateTimeFormat.preferenceKey,
            options: DateTimeFormat.allCases.map { ($0.title, $0.rawValue) }, fallback: DateTimeFormat.application.rawValue)
        dateFormatSample.identifier = .init("dateFormatSample")
        dateFormatSample.textColor = .secondaryLabelColor
        updateDateFormatSample()
        startupPicker = NSPopUpButton()
        startupPicker.addItems(withTitles: ["Restore previous tabs", "Home", "Startup folder"])
        updateStartup()
        bind(startupPicker) { [weak self] control in
            guard let self, let picker = control as? NSPopUpButton else { return }
            if picker.indexOfSelectedItem == 2, self.defaults.string(forKey: "startupFolder") == nil { self.chooseFolder(); return }
            self.defaults.set(picker.indexOfSelectedItem != 0, forKey: "disableRestore")
            if picker.indexOfSelectedItem == 1 { self.defaults.removeObject(forKey: "startupFolder") }
            self.updateStartup()
            self.changed("startupFolder")
        }
        terminalPicker = NSPopUpButton()
        updateTerminals()
        bind(terminalPicker) { [weak self] control in
            guard let self, let path = (control as? NSPopUpButton)?.selectedItem?.representedObject as? String else { return }
            self.defaults.set(path, forKey: "terminalApp")
            self.changed("terminalApp")
        }
        return stack([row("Date format", datePicker), dateFormatSample,
                      heading("Startup"), row("On launch:", startupPicker), startupPath,
                      NSStackView(views: [button("Choose Folder…") { [weak self] in self?.chooseFolder() }, button("Use Current Folder") { [weak self] in
                          guard let self, let folder = self.currentFolder() else { NSSound.beep(); return }
                          self.setStartup(folder)
                      }]),
                      heading("Terminal"), row("Terminal application:", terminalPicker), button("Choose Terminal App…") { [weak self] in self?.chooseTerminal() }])
    }
    private func updateDateFormatSample() {
        let now = Date()
        let snapshot = dateRenderer.snapshot(format: DateTimeFormat(defaults: defaults), now: now)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let year = calendar.component(.year, from: now) - 5
        let old = calendar.date(from: DateComponents(year: year, month: 12, day: 31, hour: 14, minute: 30))!
        dateFormatSample.stringValue = "\(snapshot.string(from: now.addingTimeInterval(-5))) · \(snapshot.string(from: old))"
    }
    private func tabsSettings() -> NSView {
        stack([
            heading("Opening tabs"),
            toggle("Open new folders in tabs", key: "openFoldersInTabs", fallback: true),
            toggle("Switch to newly opened tabs", key: "switchToNewTab", fallback: true),
            choice("New tab position:", key: "newTabPlacement",
                   options: [("At the end", "end"), ("After the current tab", "afterCurrent")], fallback: "end"),
            toggle("Open new tabs in dual pane", key: "alwaysOpenDualPane"),
            heading("Tab bar"),
            toggle("Show tab close buttons", key: "showTabCloseButtons", fallback: true),
            toggle("Show tab actions", key: "showTabActions", fallback: true),
            heading("Closing tabs"),
            toggle("Confirm before closing multiple tabs", key: "confirmClosingMultipleTabs", fallback: true)
        ])
    }
    private func updateStartup() {
        let path = defaults.string(forKey: "startupFolder")
        startupPicker.selectItem(at: !defaults.bool(forKey: "disableRestore") ? 0 : path == nil ? 1 : 2)
        startupPath.stringValue = path ?? "Startup folder: Home"
        startupPath.setAccessibilityLabel("Startup folder")
    }
    private func setStartup(_ url: URL) {
        defaults.set(url.path, forKey: "startupFolder")
        defaults.set(true, forKey: "disableRestore")
        updateStartup()
        changed("startupFolder")
    }
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use Startup Folder"
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard let self else { return }
            if response == .OK, let url = panel.url { self.setStartup(url) }
            else { self.updateStartup() }
        }
    }
    private func updateTerminals() {
        let path = defaults.string(forKey: "terminalApp") ?? "/System/Applications/Utilities/Terminal.app"
        var urls = terminalApps
        if !urls.contains(where: { $0.path == path }) { urls.append(URL(fileURLWithPath: path)) }
        terminalPicker.removeAllItems()
        for url in urls {
            terminalPicker.addItem(withTitle: url.deletingPathExtension().lastPathComponent)
            terminalPicker.lastItem?.representedObject = url.path
            if url.path == path { terminalPicker.select(terminalPicker.lastItem) }
        }
    }
    private func chooseTerminal() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use Terminal App"
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.defaults.set(url.path, forKey: "terminalApp")
            self.updateTerminals()
            self.changed("terminalApp")
        }
    }
    private func appearance() -> NSView {
        stack([heading("Appearance"), choice("Theme:", key: "explorerTheme", options: [("System", "system"), ("Light", "light"), ("Dark", "dark")], fallback: "system"),
               heading("File names and spacing"), size("Text size (points):", key: "explorerTextSize", options: [11, 12, 13, 14, 16, 18], fallback: 13),
               toggle("Use compact rows", key: "compactRows"), size("Icon size (points):", key: "explorerIconSize", options: Array(24...128), fallback: 48), note("Changes apply to open windows immediately."), folderAppearanceControls()])
    }
    override func showWindow(_ sender: Any?) {
        refreshFolderAppearance()
        super.showWindow(sender)
    }

    private func folderAppearanceControls() -> NSView {
        let image = button("Choose Image…") { [weak self] in self?.chooseBackgroundImage() }
        let reset = button("Reset Background") { [weak self] in
            guard let self, let folder = self.appearanceFolder else { return }
            FolderAppearance.save(nil, folder: folder, defaults: self.defaults)
            self.refreshFolderAppearance()
            self.changed("folderBackgrounds")
        }
        backgroundOpacity.isContinuous = true
        bind(backgroundColor) { [weak self] _ in
            guard let self, let color = self.backgroundColor.color.usingColorSpace(.sRGB) else { return }
            self.updateBackground { value in
                value.imagePath = nil
                value.red = color.redComponent
                value.green = color.greenComponent
                value.blue = color.blueComponent
            }
        }
        bind(backgroundOpacity) { [weak self] _ in
            guard let self else { return }
            self.updateBackground { $0.opacity = self.backgroundOpacity.doubleValue / 100 }
        }
        folderControls = [image, reset, backgroundColor, backgroundOpacity]
        refreshFolderAppearance()
        return stack([heading("Current folder background"), folderLabel, backgroundStatus,
                      image, row("Solid color:", backgroundColor), row("Opacity (0–100%):", backgroundOpacity), reset])
    }

    private func refreshFolderAppearance() {
        appearanceFolder = currentFolder()
        folderLabel.stringValue = appearanceFolder?.path ?? "Open a folder to customize its background."
        let value = FolderAppearance.load(folder: appearanceFolder, defaults: defaults)
        backgroundColor.color = value?.color ?? .white
        backgroundOpacity.doubleValue = (value?.opacity ?? 0.35) * 100
        backgroundStatus.stringValue = value.map { appearance in
            if let path = appearance.imagePath {
                return FileManager.default.isReadableFile(atPath: path) ? "Image: \(URL(fileURLWithPath: path).lastPathComponent)" : "Image unavailable. Choose another image or reset the background."
            }
            return "Solid color"
        } ?? "System background"
        for control in folderControls { control.isEnabled = appearanceFolder != nil }
    }

    private func updateBackground(_ update: (inout FolderAppearance) -> Void) {
        guard let folder = appearanceFolder else { return }
        var value = FolderAppearance.load(folder: folder, defaults: defaults) ?? FolderAppearance()
        update(&value)
        FolderAppearance.save(value, folder: folder, defaults: defaults)
        refreshFolderAppearance()
        changed("folderBackgrounds")
    }

    private func chooseBackgroundImage() {
        guard let folder = appearanceFolder else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Use Background Image"
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            guard NSImage(contentsOf: url) != nil else {
                let alert = NSAlert()
                alert.messageText = "This image could not be opened."
                alert.beginSheetModal(for: self.window!)
                return
            }
            var value = FolderAppearance.load(folder: folder, defaults: self.defaults) ?? FolderAppearance()
            value.imagePath = url.path
            FolderAppearance.save(value, folder: folder, defaults: self.defaults)
            self.refreshFolderAppearance()
            self.changed("folderBackgrounds")
        }
    }

    private func layout() -> NSView {
        func grid(_ choices: [(String, NSControl)]) -> NSGridView {
            let rows = choices.map { title, control -> [NSView] in
                control.setAccessibilityLabel(title)
                return [NSTextField(labelWithString: title), control]
            }
            let grid = NSGridView(views: rows)
            grid.rowSpacing = 10
            grid.columnSpacing = 16
            grid.column(at: 0).xPlacement = .trailing
            grid.column(at: 1).xPlacement = .leading
            grid.rowAlignment = .firstBaseline
            return grid
        }
        func group(_ title: String, _ views: [NSView]) -> NSBox {
            let box = NSBox()
            box.title = title
            box.boxType = .primary
            box.contentViewMargins = NSSize(width: 16, height: 14)
            box.setAccessibilityLabel(title)
            let content = stack(views)
            content.spacing = 10
            content.translatesAutoresizingMaskIntoConstraints = false
            let container = box.contentView!
            container.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                content.topAnchor.constraint(equalTo: container.topAnchor),
                content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
            return box
        }
        let folder = group("Folder layout", [
            grid([("Default view:", choiceControl(key: "defaultViewMode", options: FileBrowser.ViewMode.allCases.map { ($0.title, $0.rawValue) }, fallback: "details"))]),
            toggle("Remember layout and sorting for each folder", key: "rememberFolderLayout"),
            toggle("Choose layout based on folder contents", key: "adaptiveLayout"),
            toggle("Automatically fit Details columns", key: "automaticallyFitsDetailsColumns")
        ])
        dateUnitPicker = choiceControl(key: "defaultGroupDateUnit", options: FileGroupDateUnit.allCases.map { ($0.title, $0.rawValue) }, fallback: "year")
        dateUnitPicker.isEnabled = values.grouping(for: nil).isDate
        let sorting = group("Sorting and grouping", [
            grid([("Sort by:", choiceControl(key: "defaultSortField", options: SortField.allCases.map { ($0.title, $0.rawValue) }, fallback: "name")),
                  ("Group by:", choiceControl(key: "defaultIconGrouping", options: FileGrouping.allCases.map { ($0.title, $0.rawValue) }, fallback: "none")),
                  ("Date unit:", dateUnitPicker)]),
            toggle("Sort in ascending order", key: "defaultSortAscending", fallback: true),
            toggle("Show folders before files", key: "foldersFirst", fallback: true),
            note("Grouping applies to icons, list, and cards.")
        ])
        let columnGrid = NSGridView(views: [
            [toggle("Kind", key: "column.kind", fallback: true), toggle("Size", key: "column.size", fallback: true)],
            [toggle("Date Modified", key: "column.modified", fallback: true), toggle("Tags", key: "column.tags", fallback: true)],
            [toggle("Date Created", key: "column.created"), toggle("Git", key: "column.git")],
            [toggle("Date Committed", key: "column.gitDateDetails"), toggle("Commit Message", key: "column.gitMessageDetails")],
            [toggle("Last Commit Author", key: "column.gitAuthorDetails"), toggle("Commit SHA", key: "column.gitSHADetails")]
        ])
        columnGrid.rowSpacing = 8
        columnGrid.columnSpacing = 32
        columnGrid.xPlacement = .leading
        let columns = group("Default columns", [
            note("Choose the columns shown in Details view. Name is always visible."), columnGrid
        ])
        let visibility = group("Visibility", [
            toggle("Show hidden files", key: "showHiddenFiles"),
            toggle("Show sidebar", key: "showSidebar", fallback: true),
            toggle("Show details pane", key: "showDetailsPane"),
            toggle("Show preview pane", key: "showPreviewPane")
        ])
        let content = stack([folder, sorting, columns, visibility])
        for box in [folder, sorting, columns, visibility] {
            box.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        return content
    }

    private func shortcuts() -> NSView {
        let content = stack([heading("Keyboard shortcuts"), note("Click a shortcut, then press a combination containing Command or Control. Escape cancels. Conflicting shortcuts are rejected.")])
        for item in Self.menuActions() {
            let recorder = SettingsShortcutButton(item: item, defaults: defaults)
            content.addArrangedSubview(row(item.title, NSStackView(views: [recorder, button("Reset") { recorder.reset() }])))
        }
        return content
    }
    static func menuActions() -> [NSMenuItem] {
        func collect(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { item -> [NSMenuItem] in
                if let submenu = item.submenu { return collect(submenu) }
                guard item.action != nil, !item.isSeparatorItem else { return [] }
                return [item]
            }
        }
        return NSApp.mainMenu.map(collect) ?? []
    }
    static func applySavedShortcuts(defaults: UserDefaults = .standard) {
        let saved = defaults.dictionary(forKey: "customKeyboardShortcuts") as? [String: [String: String]] ?? [:]
        for item in menuActions() {
            guard let value = saved[shortcutID(item)], let key = value["key"], let raw = UInt(value["modifiers"] ?? "") else { continue }
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: raw)
        }
    }
    static func shortcutID(_ item: NSMenuItem) -> String {
        let action = item.action.map(NSStringFromSelector) ?? ""
        if let value = item.representedObject as? String { return action + ":" + value }
        if item.tag != 0 { return action + ":" + String(item.tag) }
        return action
    }
}

@MainActor
private final class SettingsShortcutButton: NSButton {
    private let menuItem: NSMenuItem
    private let defaults: UserDefaults
    private var recording = false
    init(item: NSMenuItem, defaults: UserDefaults) {
        menuItem = item
        self.defaults = defaults
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(record)
        setAccessibilityLabel("Keyboard shortcut for \(item.title)")
        updateTitle()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    @objc private func record() {
        recording = true
        title = "Press shortcut…"
        window?.makeFirstResponder(self)
    }
    override func resignFirstResponder() -> Bool {
        recording = false
        updateTitle()
        return super.resignFirstResponder()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }
    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        if event.keyCode == 53 { recording = false; updateTitle(); return }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard !flags.intersection([.command, .control]).isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1 else { NSSound.beep(); return }
        guard !ExplorerSettings.menuActions().contains(where: { $0 !== menuItem && $0.keyEquivalent.lowercased() == key && $0.keyEquivalentModifierMask.intersection([.command, .control, .option, .shift]) == flags }) else {
            title = "Already in use"
            NSAccessibility.post(element: self, notification: .titleChanged)
            return
        }
        let originalKey = menuItem.keyEquivalent
        let originalModifiers = menuItem.keyEquivalentModifierMask
        menuItem.keyEquivalent = key
        menuItem.keyEquivalentModifierMask = flags
        var saved = defaults.dictionary(forKey: "customKeyboardShortcuts") as? [String: [String: String]] ?? [:]
        let id = ExplorerSettings.shortcutID(menuItem)
        saved[id] = ["key": key, "modifiers": String(flags.rawValue), "originalKey": saved[id]?["originalKey"] ?? originalKey, "originalModifiers": saved[id]?["originalModifiers"] ?? String(originalModifiers.rawValue)]
        defaults.set(saved, forKey: "customKeyboardShortcuts")
        recording = false
        updateTitle()
    }
    func reset() {
        var saved = defaults.dictionary(forKey: "customKeyboardShortcuts") as? [String: [String: String]] ?? [:]
        let id = ExplorerSettings.shortcutID(menuItem)
        guard let value = saved[id], let key = value["originalKey"], let raw = UInt(value["originalModifiers"] ?? "") else { return }
        menuItem.keyEquivalent = key
        menuItem.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: raw)
        saved.removeValue(forKey: id)
        defaults.set(saved, forKey: "customKeyboardShortcuts")
        recording = false
        updateTitle()
    }
    private func updateTitle() {
        if menuItem.keyEquivalent.isEmpty { title = "Set Shortcut…"; return }
        let flags = menuItem.keyEquivalentModifierMask
        title = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + menuItem.keyEquivalent.uppercased()
    }
}
