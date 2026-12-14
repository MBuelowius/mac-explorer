// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

// ponytail: ResolveToolbarItemsByContext and MergeNewDefaults (adding new factory defaults to a saved layout) are left
// out until the toolbar itself reads every context; ToolbarViewModel reads AlwaysVisible, RecycleBin and OtherContexts.
@MainActor
enum ToolbarDefaultsTemplate {
    static let alwaysVisibleContextId = "AlwaysVisible"
    static let archiveFilesContextId = "ArchiveFiles"
    static let batchFilesContextId = "BatchFiles"
    static let imageFilesContextId = "ImageFiles"
    static let mediaFilesContextId = "MediaFiles"
    static let fontFilesContextId = "FontFiles"
    static let certificateFilesContextId = "CertificateFiles"
    static let recycleBinContextId = "RecycleBin"
    static let otherContextsContextId = "OtherContexts"

    // macOS: the PowerShellFiles and DriverFiles contexts are left out (#19): RunWithPowershell and InstallInfDriver
    // have no macOS counterpart, so those contexts could never hold an item.
    // Upstream's Dictionary keeps insertion order, which ContextOrder relies on; here the order is an array of pairs.
    static let defaultItemsByContext: [(String, [ToolbarItemSettingsEntry])] = [
        (alwaysVisibleContextId, [
            .init(commandGroup: "NewItem", showLabel: true),
            .init(commandCode: ToolbarItemDescriptor.separatorCommandCode, showIcon: false),
            .init(commandCode: CommandCodes.cutItem.rawValue),
            .init(commandCode: CommandCodes.copyItem.rawValue),
            .init(commandCode: CommandCodes.pasteItem.rawValue),
            .init(commandCode: CommandCodes.rename.rawValue),
            .init(commandCode: CommandCodes.shareItem.rawValue),
            .init(commandCode: CommandCodes.deleteItem.rawValue),
            .init(commandCode: CommandCodes.openProperties.rawValue)
        ]),
        (archiveFilesContextId, [.init(commandGroup: "Extract", showLabel: true)]),
        (batchFilesContextId, [.init(commandCode: CommandCodes.editInNotepad.rawValue, showLabel: true)]),
        (imageFilesContextId, [
            .init(commandGroup: "SetAs", showLabel: true),
            .init(commandCode: CommandCodes.rotateLeft.rawValue, showLabel: true),
            .init(commandCode: CommandCodes.rotateRight.rawValue, showLabel: true)
        ]),
        (mediaFilesContextId, [.init(commandCode: CommandCodes.playAll.rawValue, showLabel: true)]),
        (fontFilesContextId, [.init(commandCode: CommandCodes.installFont.rawValue, showLabel: true)]),
        (certificateFilesContextId, [.init(commandCode: CommandCodes.installCertificate.rawValue, showLabel: true)]),
        (recycleBinContextId, [
            .init(commandCode: CommandCodes.emptyRecycleBin.rawValue, showLabel: true),
            .init(commandCode: CommandCodes.restoreAllRecycleBin.rawValue, showLabel: true),
            .init(commandCode: CommandCodes.restoreRecycleBin.rawValue, showLabel: true)
        ])
    ]

    static let contextOrder = defaultItemsByContext.map(\.0) + [otherContextsContextId]

    static func createDefaultItemsByContext() -> [(String, [ToolbarItemSettingsEntry])] {
        defaultItemsByContext + [(otherContextsContextId, [])]
    }

    static func normalizeContextId(_ contextId: String?, nullFallback: String = otherContextsContextId) -> String {
        guard let contextId, !contextId.isEmpty else { return nullFallback }
        return contextOrder.contains(contextId) ? contextId : otherContextsContextId
    }
}
