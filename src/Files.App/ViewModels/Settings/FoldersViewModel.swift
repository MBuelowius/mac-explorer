// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
final class FoldersViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let userSettingsService: any IUserSettingsService
    private var settings: any IFoldersSettingsService { userSettingsService.foldersSettingsService }
    private var subscriptions: Set<AnyCancellable> = []

    // Upstream's Dictionary<K, string> keeps insertion order; Swift's does not, so the options are ordered pairs.
    let sizeUnitsOptions: [(SizeUnitTypes, String)] = [
        (.binaryUnits, "Binary".getLocalizedResource()),
        (.decimalUnits, "Decimal".getLocalizedResource())
    ]
    // macOS: OnlyForTouch and OnlyForMouse are left out (#19): a Mac has no touch input, and every reader of these
    // settings opens with one click only for Always, so the other modes all show as Never.
    let singleClickOpenModeOptions: [(SingleClickOpenMode, String)] = [
        (.never, "Never".getLocalizedResource()),
        (.always, "Always".getLocalizedResource())
    ]
    // macOS: Windows' semantic search is not available, so the card stays hidden as upstream hides it where
    // NaturalLanguageSearch.IsAvailable is false.
    let isNaturalLanguageSearchSupported = false

    init(userSettingsService: any IUserSettingsService = Ioc.default.getRequiredService(IUserSettingsService.self)) {
        self.userSettingsService = userSettingsService
        for publisher in [userSettingsService.foldersSettingsService.propertyChanged, userSettingsService.generalSettingsService.propertyChanged] {
            publisher.sink { [weak self] key in self?.propertyChanged.send(key) }.store(in: &subscriptions)
        }
    }

    var selectedDeleteConfirmationPolicyIndex: Int {
        get { settings.deleteConfirmationPolicy.rawValue }
        set { if let policy = DeleteConfirmationPolicies(rawValue: newValue) { settings.deleteConfirmationPolicy = policy } }
    }

    var showHiddenItems: Bool {
        get { settings.showHiddenItems }
        set { settings.showHiddenItems = newValue }
    }

    var showDotFiles: Bool {
        get { settings.showDotFiles }
        set { settings.showDotFiles = newValue }
    }

    private func singleClickOption(_ mode: SingleClickOpenMode) -> String {
        singleClickOpenModeOptions[mode == .always ? 1 : 0].1
    }

    private func singleClickMode(_ option: String) -> SingleClickOpenMode? {
        singleClickOpenModeOptions.first { $0.1 == option }?.0
    }

    var selectedOpenFilesWithSingleClickOption: String {
        get { singleClickOption(settings.openFilesWithSingleClick) }
        set { if let mode = singleClickMode(newValue) { settings.openFilesWithSingleClick = mode } }
    }

    var selectedOpenFoldersWithSingleClickOption: String {
        get { singleClickOption(settings.openFoldersWithSingleClick) }
        set { if let mode = singleClickMode(newValue) { settings.openFoldersWithSingleClick = mode } }
    }

    var selectedOpenFoldersInColumnsViewWithSingleClickOption: String {
        get { singleClickOption(settings.openFoldersInColumnsViewWithSingleClick) }
        set { if let mode = singleClickMode(newValue) { settings.openFoldersInColumnsViewWithSingleClick = mode } }
    }

    var openFoldersNewTab: Bool {
        get { settings.openFoldersInNewTab }
        set { settings.openFoldersInNewTab = newValue }
    }

    var calculateFolderSizes: Bool {
        get { settings.calculateFolderSizes }
        set { settings.calculateFolderSizes = newValue }
    }

    var scrollToPreviousFolderWhenNavigatingUp: Bool {
        get { settings.scrollToPreviousFolderWhenNavigatingUp }
        set { settings.scrollToPreviousFolderWhenNavigatingUp = newValue }
    }

    var showFileExtensions: Bool {
        get { settings.showFileExtensions }
        set { settings.showFileExtensions = newValue }
    }

    var showThumbnails: Bool {
        get { settings.showThumbnails }
        set { settings.showThumbnails = newValue }
    }

    var selectFilesOnHover: Bool {
        get { settings.selectFilesOnHover }
        set { settings.selectFilesOnHover = newValue }
    }

    var doubleClickToGoUp: Bool {
        get { settings.doubleClickToGoUp }
        set { settings.doubleClickToGoUp = newValue }
    }

    var showFileExtensionWarning: Bool {
        get { settings.showFileExtensionWarning }
        set { settings.showFileExtensionWarning = newValue }
    }

    var showCheckboxesWhenSelectingItems: Bool {
        get { settings.showCheckboxesWhenSelectingItems }
        set { settings.showCheckboxesWhenSelectingItems = newValue }
    }

    var enableNaturalLanguageSearch: Bool {
        get { userSettingsService.generalSettingsService.enableNaturalLanguageSearch }
        set { userSettingsService.generalSettingsService.enableNaturalLanguageSearch = newValue }
    }

    var sizeUnitFormat: String {
        get { sizeUnitsOptions.first { $0.0 == settings.sizeUnitFormat }?.1 ?? "" }
        set { if let key = sizeUnitsOptions.first(where: { $0.1 == newValue })?.0 { settings.sizeUnitFormat = key } }
    }
}
