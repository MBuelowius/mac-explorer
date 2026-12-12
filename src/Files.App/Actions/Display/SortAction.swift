// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class SortByAction: IToggleAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var hotKey: HotKey { .none }
    var category: ActionCategory { .sorting }
    var extendedLabel: String { description }
    var option: SortOption { .name }
    var isExecutable: Bool { content.shellPage != nil }
    var isOn: Bool { display.sortOption == option }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortOption = option
        display.updateOpenTabsPreferences()
    }
}

final class SortByNameAction: SortByAction {
    override var label: String { "Name".getLocalizedResource() }

    override var description: String { "SortByNameDescription".getLocalizedResource() }

    override var option: SortOption { .name }
}

final class SortByDateModifiedAction: SortByAction {
    override var label: String { "DateModifiedLowerCase".getLocalizedResource() }

    override var description: String { "SortByDateModifiedDescription".getLocalizedResource() }

    override var option: SortOption { .dateModified }
}

final class SortByDateCreatedAction: SortByAction {
    override var label: String { "DateCreated".getLocalizedResource() }

    override var description: String { "SortByDateCreatedDescription".getLocalizedResource() }

    override var option: SortOption { .dateCreated }
}

final class SortBySizeAction: SortByAction {
    override var label: String { "Size".getLocalizedResource() }

    override var description: String { "SortBySizeDescription".getLocalizedResource() }

    override var option: SortOption { .size }
}

final class SortByTypeAction: SortByAction {
    override var label: String { "Type".getLocalizedResource() }

    override var description: String { "SortByTypeDescription".getLocalizedResource() }

    override var option: SortOption { .fileType }
}

final class SortBySyncStatusAction: SortByAction {
    override var label: String { "SyncStatus".getLocalizedResource() }

    override var description: String { "SortBySyncStatusDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .cloudDrive
    }

    override var option: SortOption { .syncStatus }
}

final class SortByTagAction: SortByAction {
    override var label: String { "FileTags".getLocalizedResource() }

    override var description: String { "SortByTagDescription".getLocalizedResource() }

    override var option: SortOption { .fileTag }
}

final class SortByPathAction: SortByAction {
    override var label: String { "Path".getLocalizedResource() }

    override var description: String { "SortByPathDescription".getLocalizedResource() }

    override var extendedLabel: String { label }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .searchResults
    }

    override var option: SortOption { .path }
}

final class SortByOriginalFolderAction: SortByAction {
    override var label: String { "OriginalFolder".getLocalizedResource() }

    override var description: String { "SortByOriginalFolderDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: SortOption { .originalFolder }
}

final class SortByDateDeletedAction: SortByAction {
    override var label: String { "DateDeleted".getLocalizedResource() }

    override var description: String { "SortByDateDeletedDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: SortOption { .dateDeleted }
}

struct SortAscendingAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SortItemsAscending".getLocalizedResource() }

    var description: String { "SortAscendingDescription".getLocalizedResource() }

    var category: ActionCategory { .sorting }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    var isOn: Bool { display.sortDirection == .ascending }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortDirection = .ascending
        display.updateOpenTabsPreferences()
    }
}

struct SortDescendingAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SortItemsDescending".getLocalizedResource() }

    var description: String { "SortDescendingDescription".getLocalizedResource() }

    var category: ActionCategory { .sorting }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    var isOn: Bool { display.sortDirection == .descending }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortDirection = .descending
        display.updateOpenTabsPreferences()
    }
}

struct ToggleSortDirectionAction: IAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "ToggleSortDirection".getLocalizedResource() }

    var description: String { "ToggleSortDirectionDescription".getLocalizedResource() }

    var category: ActionCategory { .sorting }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        display.sortDirection = display.sortDirection == .descending ? .ascending : .descending
        display.updateOpenTabsPreferences()
    }
}
