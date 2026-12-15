// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class GeneralViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let userSettingsService: any IUserSettingsService
    private var settings: any IGeneralSettingsService { userSettingsService.generalSettingsService }
    private var subscription: AnyCancellable?

    var showRestartControl = false { didSet { propertyChanged.send("ShowRestartControl") } }
    let dateFormats: [DateTimeFormatItem]
    var appLanguages: [AppLanguageItem] { AppLanguageHelper.supportedLanguages }
    let shellPaneArrangementTypes: [(ShellPaneArrangement, String)] = [
        (.vertical, "Vertical".getLocalizedResource()),
        (.horizontal, "Horizontal".getLocalizedResource())
    ]

    init(userSettingsService: any IUserSettingsService = Ioc.default.getRequiredService(IUserSettingsService.self),
         formatters: any IDateTimeFormatterFactory = Ioc.default.getRequiredService(IDateTimeFormatterFactory.self)) {
        self.userSettingsService = userSettingsService
        let sampleDate1 = Date().addingTimeInterval(-5)
        let year = Calendar.current.component(.year, from: sampleDate1)
        let sampleDate2 = Calendar.current.date(from: DateComponents(year: year - 5, month: 12, day: 31, hour: 14, minute: 30)) ?? sampleDate1
        dateFormats = [DateTimeFormats.application, .system, .universal].map {
            DateTimeFormatItem(formatter: formatters.getDateTimeFormatter($0), sampleDate1: sampleDate1, sampleDate2: sampleDate2)
        }
        subscription = userSettingsService.generalSettingsService.propertyChanged.sink { [weak self] key in
            self?.propertyChanged.send(key)
        }
    }

    var selectedDateTimeFormatIndex: Int {
        get { dateTimeFormat.rawValue }
        set { dateTimeFormat = DateTimeFormats(rawValue: newValue) ?? .application }
    }

    var selectedAppLanguageIndex: Int {
        get { appLanguages.firstIndex(of: AppLanguageHelper.preferredLanguage) ?? 0 }
        set {
            guard AppLanguageHelper.tryChange(newValue) else { return }
            propertyChanged.send("SelectedAppLanguageIndex")
            showRestartControl = true
        }
    }

    func doRestart() {
        // Tells the app to restore tabs when it's next launched
        userSettingsService.appSettingsService.restoreTabsOnStartup = true
        // macOS: launching files-dev: and Environment.Exit -> reopen this bundle once this process has quit, so
        // applicationWillTerminate saves the session tabs first.
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = [
            "-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"",
            Bundle.main.bundlePath
        ]
        do { try relaunch.run() } catch {
            NSApp.presentError(error)
            return
        }
        NSApp.terminate(nil)
    }

    func doCancelRestart() { showRestartControl = false }

    // Upstream binds IsSelected of each item to one of three flags; one index write keeps them exclusive.
    var selectedStartupSettingIndex: Int {
        get { continueLastSessionOnStartUp ? 1 : openASpecificPageOnStartup ? 2 : 0 }
        set {
            openNewTabPageOnStartup = newValue == 0
            continueLastSessionOnStartUp = newValue == 1
            openASpecificPageOnStartup = newValue == 2
        }
    }

    var openNewTabPageOnStartup: Bool {
        get { settings.openNewTabOnStartup }
        set { settings.openNewTabOnStartup = newValue }
    }

    var continueLastSessionOnStartUp: Bool {
        get { settings.continueLastSessionOnStartUp }
        set { settings.continueLastSessionOnStartUp = newValue }
    }

    var openASpecificPageOnStartup: Bool {
        get { settings.openSpecificPageOnStartup }
        set { settings.openSpecificPageOnStartup = newValue }
    }

    var pagesOnStartupList: [PageOnStartupViewModel] {
        get { (settings.tabsOnStartupList ?? []).map(PageOnStartupViewModel.init) }
        set { settings.tabsOnStartupList = newValue.isEmpty ? nil : newValue.map(\.path) }
    }

    func addPage(_ path: String? = nil) {
        var path = path
        if path?.isEmpty ?? true {
            // macOS: the Win32 folder picker -> NSOpenPanel.
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            guard panel.runModal() == .OK, let url = panel.url else { return }
            path = url.path
        }
        if let path { pagesOnStartupList.append(PageOnStartupViewModel(path)) }
    }

    func removePage(_ page: PageOnStartupViewModel) {
        if let index = pagesOnStartupList.firstIndex(where: { $0.path == page.path }) { pagesOnStartupList.remove(at: index) }
    }

    var showOpenInNewPane: Bool {
        get { settings.showOpenInNewPane }
        set { settings.showOpenInNewPane = newValue }
    }

    var showCreateFolderWithSelection: Bool {
        get { settings.showCreateFolderWithSelection }
        set { settings.showCreateFolderWithSelection = newValue }
    }

    var showCopyPath: Bool {
        get { settings.showCopyPath }
        set { settings.showCopyPath = newValue }
    }

    var showCreateShortcut: Bool {
        get { settings.showCreateShortcut }
        set { settings.showCreateShortcut = newValue }
    }

    var openTabInExistingInstance: Bool {
        get { settings.openTabInExistingInstance }
        set { settings.openTabInExistingInstance = newValue }
    }

    var alwaysOpenDualPaneInNewTab: Bool {
        get { settings.alwaysOpenDualPaneInNewTab }
        set { settings.alwaysOpenDualPaneInNewTab = newValue }
    }

    var alwaysSwitchToNewlyOpenedTab: Bool {
        get { settings.alwaysSwitchToNewlyOpenedTab }
        set { settings.alwaysSwitchToNewlyOpenedTab = newValue }
    }

    var selectedTabScrollDirectionIndex: Int {
        get { settings.reverseTabScrollDirection ? 1 : 0 }
        set { settings.reverseTabScrollDirection = newValue == 1 }
    }

    var dateFormatSample: String {
        let format = dateFormats[selectedDateTimeFormatIndex]
        return "DateFormatSample".getLocalizedResource()
            .replacingOccurrences(of: "{0}", with: format.sample1)
            .replacingOccurrences(of: "{1}", with: format.sample2)
    }

    var dateTimeFormat: DateTimeFormats {
        get { settings.dateTimeFormat }
        set { settings.dateTimeFormat = newValue }
    }

    var showQuickAccessWidget: Bool {
        get { settings.showQuickAccessWidget }
        set { settings.showQuickAccessWidget = newValue }
    }

    var showDrivesWidget: Bool {
        get { settings.showDrivesWidget }
        set { settings.showDrivesWidget = newValue }
    }

    var showNetworkLocationsWidget: Bool {
        get { settings.showNetworkLocationsWidget }
        set { settings.showNetworkLocationsWidget = newValue }
    }

    var showFileTagsWidget: Bool {
        get { settings.showFileTagsWidget }
        set { settings.showFileTagsWidget = newValue }
    }

    var showRecentFilesWidget: Bool {
        get { settings.showRecentFilesWidget }
        set { settings.showRecentFilesWidget = newValue }
    }

    var showPinToSideBar: Bool {
        get { settings.showPinToSideBar }
        set { settings.showPinToSideBar = newValue }
    }

    var showEditTagsMenu: Bool {
        get { settings.showEditTagsMenu }
        set { settings.showEditTagsMenu = newValue }
    }

    var showOpenInNewTab: Bool {
        get { settings.showOpenInNewTab }
        set { settings.showOpenInNewTab = newValue }
    }

    var showCompressionOptions: Bool {
        get { settings.showCompressionOptions }
        set { settings.showCompressionOptions = newValue }
    }

    var showOpenInNewWindow: Bool {
        get { settings.showOpenInNewWindow }
        set { settings.showOpenInNewWindow = newValue }
    }

    var showOpenTerminal: Bool {
        get { settings.showOpenTerminal }
        set { settings.showOpenTerminal = newValue }
    }

    var selectedShellPaneArrangementType: String {
        get { shellPaneArrangementTypes.first { $0.0 == settings.shellPaneArrangementOption }?.1 ?? "" }
        set {
            if let key = shellPaneArrangementTypes.first(where: { $0.1 == newValue })?.0 { settings.shellPaneArrangementOption = key }
        }
    }

    var enableSmoothScrolling: Bool {
        get { settings.enableSmoothScrolling }
        set { settings.enableSmoothScrolling = newValue }
    }
}

struct PageOnStartupViewModel {
    let path: String
    var text: String { path == "Home" ? "Home".getLocalizedResource() : path }

    init(_ path: String) { self.path = path }
}

@MainActor
struct DateTimeFormatItem {
    let label: String
    let sample1: String
    let sample2: String

    init(formatter: any IDateTimeFormatter, sampleDate1: Date, sampleDate2: Date) {
        label = formatter.name
        sample1 = formatter.toShortLabel(sampleDate1)
        sample2 = formatter.toShortLabel(sampleDate2)
    }
}
