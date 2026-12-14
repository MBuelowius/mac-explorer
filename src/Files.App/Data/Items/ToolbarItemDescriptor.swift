// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

@MainActor
final class ToolbarItemDescriptor {
    private static let groupPrefix = "Group:"
    static let separatorCommandCode = "Separator"

    let commandCode: String
    let contextId: String
    let extendedDisplayName: String
    var extendedDisplayNameWithGroupSuffix: String { isGroup ? "\(extendedDisplayName) ..." : extendedDisplayName }
    let categoryPath: String
    let glyph: RichGlyph
    let isGroup: Bool
    let isSeparator: Bool
    var hasIcon: Bool { !isSeparator && !glyph.isNone }
    var showLabel: Bool
    var showIcon: Bool

    private init(_ commandCode: String, _ contextId: String, _ extendedDisplayName: String,
                 _ categoryPath: String, _ glyph: RichGlyph, isGroup: Bool, isSeparator: Bool = false,
                 showIcon: Bool = true, showLabel: Bool = false) {
        (self.commandCode, self.contextId, self.extendedDisplayName, self.categoryPath, self.glyph) =
            (commandCode, contextId, extendedDisplayName, categoryPath, glyph)
        (self.isGroup, self.isSeparator) = (isGroup, isSeparator)
        self.showIcon = showIcon && !isSeparator && !glyph.isNone
        self.showLabel = showLabel
    }

    static func fromCommand(_ cmd: any IRichCommand, showIcon: Bool = true, showLabel: Bool = false, contextId: String? = nil) -> Self {
        .init(cmd.code.rawValue, contextId ?? toolbarSectionId(cmd.code), cmd.extendedLabel,
              categoryPath(cmd.category), cmd.glyph, isGroup: false, showIcon: showIcon, showLabel: showLabel)
    }

    static func fromGroup(_ grp: CommandGroup, showIcon: Bool = true, showLabel: Bool = false, contextId: String? = nil) -> Self {
        .init(groupPrefix + grp.name, contextId ?? toolbarSectionId(grp), grp.displayName,
              categoryPath(grp.category), grp.glyph, isGroup: true, showIcon: showIcon, showLabel: showLabel)
    }

    static func createSeparator(_ contextId: String) -> Self {
        let separator = "Separator".getLocalizedResource()
        return .init(separatorCommandCode, contextId, separator, "", .none, isGroup: false, isSeparator: true,
                     showIcon: false, showLabel: false)
    }

    static func resolve(_ entry: ToolbarItemSettingsEntry, _ commands: any ICommandManager, _ contextId: String) -> ToolbarItemDescriptor? {
        if let groupName = entry.commandGroup, !groupName.isEmpty {
            return commands.groups.all.first { $0.name == groupName }
                .map { fromGroup($0, showIcon: entry.showIcon, showLabel: entry.showLabel, contextId: contextId) }
        }
        guard let code = entry.commandCode, !code.isEmpty else { return nil }
        if code == separatorCommandCode { return createSeparator(contextId) }
        guard let commandCode = CommandCodes(rawValue: code), commandCode != .none, commands[commandCode].code != .none else { return nil }
        return fromCommand(commands[commandCode], showIcon: entry.showIcon, showLabel: entry.showLabel, contextId: contextId)
    }

    static func getAvailableItems(_ contextId: String, _ commands: any ICommandManager) -> [ToolbarItemDescriptor] {
        let accessible = { (code: CommandCodes) in code != .none && commands[code].code != .none && commands[code].isAccessibleGlobally }
        let groups = commands.groups.all.filter { !$0.name.isEmpty && ($0.commands.isEmpty || $0.commands.contains(where: accessible)) }
        return [createSeparator(contextId)] + groups.map { fromGroup($0, contextId: contextId) }
            + commands.all.filter { accessible($0.code) }.map { fromCommand($0, contextId: contextId) }
    }

    // ponytail: every category path is one segment here, so the tree is one level of categories; upstream splits " / ".
    static func buildAvailableTree(_ items: [ToolbarItemDescriptor], flat: Bool = false) -> [ToolbarAvailableTreeItem] {
        let sorted = items.sorted {
            let category = flat ? .orderedSame : $0.categoryPath.caseInsensitiveCompare($1.categoryPath)
            return category == .orderedSame
                ? $0.extendedDisplayName.caseInsensitiveCompare($1.extendedDisplayName) == .orderedAscending
                : category == .orderedAscending
        }
        var roots: [ToolbarAvailableTreeItem] = []
        for item in sorted {
            let node = ToolbarAvailableTreeItem(item.extendedDisplayNameWithGroupSuffix, item)
            guard !flat, !item.categoryPath.isEmpty else {
                roots.append(node)
                continue
            }
            let parent = roots.first { $0.toolbarItem == nil && $0.displayName == item.categoryPath }
                ?? ToolbarAvailableTreeItem(item.categoryPath)
            if parent.children.isEmpty { roots.append(parent) }
            parent.children.append(node)
        }
        return roots
    }

    static func buildKnownContextIds(_ commands: any ICommandManager) -> [String] {
        var known = Set(ToolbarDefaultsTemplate.defaultItemsByContext.map(\.0) + [ToolbarDefaultsTemplate.otherContextsContextId])
        for group in commands.groups.all where !group.name.isEmpty { known.insert(toolbarSectionId(group)) }
        for cmd in commands.all where cmd.code != .none && cmd.isAccessibleGlobally { known.insert(toolbarSectionId(cmd.code)) }
        return ToolbarDefaultsTemplate.contextOrder.filter(known.contains)
    }

    static func normalizeSettingsByContext(_ contextIds: [String], _ saved: [String: [ToolbarItemSettingsEntry]])
        -> [(String, [ToolbarItemSettingsEntry])] {
        var result = contextIds.map { ($0, [ToolbarItemSettingsEntry]()) }
        for (key, entries) in saved {
            let id = ToolbarDefaultsTemplate.normalizeContextId(key)
            if let index = result.firstIndex(where: { $0.0 == id }) { result[index].1 += entries }
        }
        return result
    }

    static func getContextDisplayName(_ contextId: String) -> String {
        let known = ToolbarDefaultsTemplate.defaultItemsByContext.map(\.0)
        return (known.contains(contextId) ? contextId : ToolbarDefaultsTemplate.otherContextsContextId).getLocalizedResource()
    }

    func toSettingsEntry() -> ToolbarItemSettingsEntry {
        isGroup
            ? .init(commandGroup: String(commandCode.dropFirst(Self.groupPrefix.count)), showIcon: hasIcon && showIcon, showLabel: showLabel)
            : .init(commandCode: isSeparator ? Self.separatorCommandCode : commandCode, showIcon: hasIcon && showIcon, showLabel: showLabel)
    }

    private static func toolbarSectionId(_ group: CommandGroup) -> String {
        switch group.name {
        case "Extract": ToolbarDefaultsTemplate.archiveFilesContextId
        case "SetAs": ToolbarDefaultsTemplate.imageFilesContextId
        default: ToolbarDefaultsTemplate.alwaysVisibleContextId
        }
    }

    private static func toolbarSectionId(_ code: CommandCodes) -> String {
        switch code {
        case .decompressArchive, .decompressArchiveHere, .decompressArchiveHereSmart, .decompressArchiveToChildFolder:
            ToolbarDefaultsTemplate.archiveFilesContextId
        case .editInNotepad: ToolbarDefaultsTemplate.batchFilesContextId
        case .setAsWallpaperBackground, .setAsLockscreenBackground, .setAsAppBackground, .setAsSlideshowBackground, .rotateLeft, .rotateRight:
            ToolbarDefaultsTemplate.imageFilesContextId
        case .playAll: ToolbarDefaultsTemplate.mediaFilesContextId
        case .installFont: ToolbarDefaultsTemplate.fontFilesContextId
        case .installCertificate: ToolbarDefaultsTemplate.certificateFilesContextId
        case .emptyRecycleBin, .restoreAllRecycleBin, .restoreRecycleBin: ToolbarDefaultsTemplate.recycleBinContextId
        default: ToolbarDefaultsTemplate.otherContextsContextId
        }
    }

    // ActionCategoryConverter.ToLocalizedCategoryPath; upstream labels an Unspecified command General as well.
    private static func categoryPath(_ category: ActionCategory) -> String {
        let key = switch category {
        case .archive: "Archive"
        case .display: "Display"
        case .edit: "Edit"
        case .fileSystem: "FileSystem"
        case .grouping: "GroupBy"
        case .git: "Git"
        case .image: "PropertySectionImage"
        case .install: "Install"
        case .layout: "Layout"
        case .media: "PropertySectionMedia"
        case .navigation: "Navigation"
        case .create: "Create"
        case .open: "Open"
        case .run: "Run"
        case .selection: "Selection"
        case .show: "Show"
        case .sorting: "SortBy"
        case .start: "Start"
        case .window: "Window"
        case .theme: "SettingsAppearanceTheme"
        case .dualPane: "DualPaneCategory"
        case .unspecified: "General"
        }
        return key.getLocalizedResource()
    }
}

@MainActor
final class ToolbarAvailableTreeItem {
    let displayName: String
    let toolbarItem: ToolbarItemDescriptor?
    var children: [ToolbarAvailableTreeItem] = []

    init(_ displayName: String, _ toolbarItem: ToolbarItemDescriptor? = nil) {
        self.displayName = displayName
        self.toolbarItem = toolbarItem
    }
}
