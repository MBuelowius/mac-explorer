// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
final class DisplayPageContext: IDisplayPageContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let context: any IMultiPanesContext
    private let settings: any ILayoutSettingsService
    private var activePaneChanges: AnyCancellable?
    private var paneChanges: AnyCancellable?
    private var settingsChanges: AnyCancellable?

    private var pane: (any IShellPage)? { context.activePaneOrColumn }
    var isLayoutAdaptiveEnabled: Bool { !settings.syncFolderPreferencesAcrossDirectories }

    var layoutType: LayoutTypes {
        get { !isLayoutAdaptiveEnabled && pane?.layoutType == .adaptive ? displayedLayoutType : pane?.layoutType ?? .none }
        set { if newValue != .none && (newValue != .adaptive || isLayoutAdaptiveEnabled) { pane?.layoutType = newValue } }
    }
    var displayedLayoutType: LayoutTypes { pane?.displayedLayoutType ?? .none }

    var sortOption: SortOption {
        get { pane?.sortOption ?? .name }
        set { pane?.sortOption = newValue }
    }

    var sortDirection: SortDirection {
        get { pane?.sortDirection ?? .ascending }
        set { pane?.sortDirection = newValue }
    }

    var groupOption: GroupOption {
        get { pane?.groupOption ?? .none }
        set { pane?.groupOption = newValue }
    }

    var groupDirection: SortDirection {
        get { pane?.groupDirection ?? .ascending }
        set { pane?.groupDirection = newValue }
    }

    var groupByDateUnit: GroupByDateUnit {
        get { pane?.groupByDateUnit ?? .year }
        set { pane?.groupByDateUnit = newValue }
    }

    var sortDirectoriesAlongsideFiles: Bool {
        get { pane?.sortDirectoriesAlongsideFiles ?? false }
        set { pane?.sortDirectoriesAlongsideFiles = newValue }
    }

    var sortFilesFirst: Bool {
        get { pane?.sortFilesFirst ?? false }
        set { pane?.sortFilesFirst = newValue }
    }

    init(context: any IMultiPanesContext, settings: any ILayoutSettingsService) {
        self.context = context
        self.settings = settings
        activePaneChanges = context.activePaneChanged.sink { [weak self] in self?.observePane() }
        settingsChanges = settings.propertyChanged.sink { [weak self] name in
            if name == "SyncFolderPreferencesAcrossDirectories" {
                self?.propertyChanged.send("isLayoutAdaptiveEnabled")
            }
        }
        observePane()
    }

    func updateOpenTabsPreferences() {
        pane?.updateOpenTabsPreferences()
    }

    private func observePane() {
        paneChanges = pane?.propertyChanged.sink { [weak self] name in self?.propertyChanged.send(name) }
        propertyChanged.send("")
    }
}
