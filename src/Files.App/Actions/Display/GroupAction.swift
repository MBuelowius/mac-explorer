// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class GroupByAction: IToggleAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var hotKey: HotKey { .none }
    var category: ActionCategory { .grouping }
    var extendedLabel: String { description }
    var option: GroupOption { .none }
    var isExecutable: Bool { content.shellPage != nil }
    var isOn: Bool { display.groupOption == option }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupOption = option
        display.updateOpenTabsPreferences()
    }
}

final class GroupByNoneAction: GroupByAction {
    override var label: String { "None".getLocalizedResource() }

    override var description: String { "GroupByNoneDescription".getLocalizedResource() }

    override var extendedLabel: String { label }

    override var option: GroupOption { .none }
}

final class GroupByNameAction: GroupByAction {
    override var label: String { "Name".getLocalizedResource() }

    override var description: String { "GroupByNameDescription".getLocalizedResource() }

    override var option: GroupOption { .name }
}

final class GroupByDateModifiedAction: GroupByAction {
    override var label: String { "DateModifiedLowerCase".getLocalizedResource() }

    override var description: String { "GroupByDateModifiedDescription".getLocalizedResource() }

    override var option: GroupOption { .dateModified }
}

final class GroupBySizeAction: GroupByAction {
    override var label: String { "Size".getLocalizedResource() }

    override var description: String { "GroupBySizeDescription".getLocalizedResource() }

    override var option: GroupOption { .size }
}

final class GroupByTypeAction: GroupByAction {
    override var label: String { "Type".getLocalizedResource() }

    override var description: String { "GroupByTypeDescription".getLocalizedResource() }

    override var option: GroupOption { .fileType }
}

final class GroupBySyncStatusAction: GroupByAction {
    override var label: String { "SyncStatus".getLocalizedResource() }

    override var description: String { "GroupBySyncStatusDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .cloudDrive
    }

    override var option: GroupOption { .syncStatus }
}

final class GroupByTagAction: GroupByAction {
    override var label: String { "FileTags".getLocalizedResource() }

    override var description: String { "GroupByTagDescription".getLocalizedResource() }

    override var option: GroupOption { .fileTag }
}

final class GroupByOriginalFolderAction: GroupByAction {
    override var label: String { "OriginalFolder".getLocalizedResource() }

    override var description: String { "GroupByOriginalFolderDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: GroupOption { .originalFolder }
}

final class GroupByDateDeletedAction: GroupByAction {
    override var label: String { "DateDeleted".getLocalizedResource() }

    override var description: String { "GroupByDateDeletedDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: GroupOption { .dateDeleted }
}

final class GroupByFolderPathAction: GroupByAction {
    override var label: String { "FolderPath".getLocalizedResource() }

    override var description: String { "GroupByFolderPathDescription".getLocalizedResource() }

    override var extendedLabel: String { label }

    override var isExecutable: Bool {
        super.isExecutable && [.library, .searchResults].contains(content.pageType)
    }

    override var option: GroupOption { .folderPath }
}

@MainActor
class GroupByDateAction: IToggleAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var hotKey: HotKey { .none }
    var category: ActionCategory { .grouping }
    var extendedLabel: String { description }
    var option: GroupOption { .none }
    var dateUnit: GroupByDateUnit { .year }
    var isExecutable: Bool { content.shellPage != nil }
    var isOn: Bool { display.groupOption == option && display.groupByDateUnit == dateUnit }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupOption = option
        display.groupByDateUnit = dateUnit
        display.updateOpenTabsPreferences()
    }
}

final class GroupByDateModifiedYearAction: GroupByDateAction {
    override var label: String { "Year".getLocalizedResource() }

    override var description: String { "GroupByDateModifiedYearDescription".getLocalizedResource() }

    override var option: GroupOption { .dateModified }
    override var dateUnit: GroupByDateUnit { .year }
}

final class GroupByDateModifiedMonthAction: GroupByDateAction {
    override var label: String { "Month".getLocalizedResource() }

    override var description: String { "GroupByDateModifiedMonthDescription".getLocalizedResource() }

    override var option: GroupOption { .dateModified }
    override var dateUnit: GroupByDateUnit { .month }
}

final class GroupByDateModifiedDayAction: GroupByDateAction {
    override var label: String { "Day".getLocalizedResource() }

    override var description: String { "GroupByDateModifiedDayDescription".getLocalizedResource() }

    override var option: GroupOption { .dateModified }
    override var dateUnit: GroupByDateUnit { .day }
}

final class GroupByDateDeletedYearAction: GroupByDateAction {
    override var label: String { "Year".getLocalizedResource() }

    override var description: String { "GroupByDateDeletedYearDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: GroupOption { .dateDeleted }
    override var dateUnit: GroupByDateUnit { .year }
}

final class GroupByDateDeletedMonthAction: GroupByDateAction {
    override var label: String { "Month".getLocalizedResource() }

    override var description: String { "GroupByDateDeletedMonthDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: GroupOption { .dateDeleted }
    override var dateUnit: GroupByDateUnit { .month }
}

final class GroupByDateDeletedDayAction: GroupByDateAction {
    override var label: String { "Day".getLocalizedResource() }

    override var description: String { "GroupByDateDeletedDayDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType == .recycleBin
    }

    override var option: GroupOption { .dateDeleted }
    override var dateUnit: GroupByDateUnit { .day }
}

struct GroupAscendingAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "OrderGroupsAscending".getLocalizedResource() }

    var description: String { "GroupAscendingDescription".getLocalizedResource() }

    var category: ActionCategory { .grouping }

    var isExecutable: Bool {
        content.shellPage != nil && display.groupOption != .none
    }

    var isOn: Bool { display.groupDirection == .ascending }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupDirection = .ascending
        display.updateOpenTabsPreferences()
    }
}

struct GroupDescendingAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "OrderGroupsDescending".getLocalizedResource() }

    var description: String { "GroupDescendingDescription".getLocalizedResource() }

    var category: ActionCategory { .grouping }

    var isExecutable: Bool {
        content.shellPage != nil && display.groupOption != .none
    }

    var isOn: Bool { display.groupDirection == .descending }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupDirection = .descending
        display.updateOpenTabsPreferences()
    }
}

struct GroupByYearAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Year".getLocalizedResource() }

    var description: String { "GroupByYearDescription".getLocalizedResource() }

    var category: ActionCategory { .grouping }

    var isExecutable: Bool {
        content.shellPage != nil && [.dateModified, .dateCreated, .dateDeleted].contains(display.groupOption)
    }

    var isOn: Bool { display.groupByDateUnit == .year }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupByDateUnit = .year
        display.updateOpenTabsPreferences()
    }
}

struct GroupByMonthAction: IToggleAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Month".getLocalizedResource() }

    var description: String { "GroupByMonthDescription".getLocalizedResource() }

    var category: ActionCategory { .grouping }

    var isExecutable: Bool {
        content.shellPage != nil && [.dateModified, .dateCreated, .dateDeleted].contains(display.groupOption)
    }

    var isOn: Bool { display.groupByDateUnit == .month }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupByDateUnit = .month
        display.updateOpenTabsPreferences()
    }
}

struct ToggleGroupDirectionAction: IAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "GroupOrder".getLocalizedResource() }

    var description: String { "ToggleGroupDirectionDescription".getLocalizedResource() }

    var category: ActionCategory { .grouping }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        display.groupDirection = display.groupDirection == .descending ? .ascending : .descending
        display.updateOpenTabsPreferences()
    }
}

struct ToggleGroupByDateUnitAction: IAction {
    unowned let ioc: Ioc

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "ToggleGroupingUnit".getLocalizedResource() }

    var description: String { "ToggleGroupByDateUnitDescription".getLocalizedResource() }

    var category: ActionCategory { .grouping }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        switch display.groupByDateUnit {
        case .year: display.groupByDateUnit = .month
        case .month: display.groupByDateUnit = .day
        case .day: display.groupByDateUnit = .year
        }
        display.updateOpenTabsPreferences()
    }
}
