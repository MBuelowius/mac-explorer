// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Observation

@MainActor
final class FoldersSettingsService: BaseObservableJsonSettings, IFoldersSettingsService {
    private let observation = ObservationRegistrar()

    override func onSharedSettingChanged(_ name: String) {
        switch name {
        case "ShowFileExtensions":
            observation.withMutation(of: self, keyPath: \.showFileExtensions) {}
        case "SizeUnitFormat":
            observation.withMutation(of: self, keyPath: \.sizeUnitFormat) {}
        default: break
        }
        super.onSharedSettingChanged(name)
    }

    override init(sharingContext: any ISettingsSharingContext) {
        super.init(sharingContext: sharingContext)
        migrateLegacySingleClickSettings()
    }

    var showHiddenItems: Bool {
        get { get(false, key: "ShowHiddenItems") }
        set { set(newValue, key: "ShowHiddenItems") }
    }

    // macOS: the Windows protected operating-system file filter -> retained in JSON for compatibility.
    var showProtectedSystemFiles: Bool {
        get { get(false, key: "ShowProtectedSystemFiles") }
        set { set(newValue, key: "ShowProtectedSystemFiles") }
    }

    // macOS: visibility of NTFS alternate data streams -> retained in JSON for compatibility.
    var areAlternateStreamsVisible: Bool {
        get { get(false, key: "AreAlternateStreamsVisible") }
        set { set(newValue, key: "AreAlternateStreamsVisible") }
    }

    var showDotFiles: Bool {
        get { get(true, key: "ShowDotFiles") }
        set { set(newValue, key: "ShowDotFiles") }
    }

    var openFilesWithSingleClick: SingleClickOpenMode {
        get { get(.onlyForTouch, key: "OpenFilesWithSingleClick") }
        set { set(newValue, key: "OpenFilesWithSingleClick") }
    }

    var openFoldersWithSingleClick: SingleClickOpenMode {
        get { get(.onlyForTouch, key: "OpenFoldersWithSingleClick") }
        set { set(newValue, key: "OpenFoldersWithSingleClick") }
    }

    var openFoldersInColumnsViewWithSingleClick: SingleClickOpenMode {
        get { get(.always, key: "OpenFoldersInColumnsViewWithSingleClick") }
        set { set(newValue, key: "OpenFoldersInColumnsViewWithSingleClick") }
    }

    var openFoldersInNewTab: Bool {
        get { get(false, key: "OpenFoldersInNewTab") }
        set { set(newValue, key: "OpenFoldersInNewTab") }
    }

    var scrollToPreviousFolderWhenNavigatingUp: Bool {
        get { get(true, key: "ScrollToPreviousFolderWhenNavigatingUp") }
        set { set(newValue, key: "ScrollToPreviousFolderWhenNavigatingUp") }
    }

    var calculateFolderSizes: Bool {
        get { get(false, key: "CalculateFolderSizes") }
        set { set(newValue, key: "CalculateFolderSizes") }
    }

    var showFileExtensions: Bool {
        get {
            observation.access(self, keyPath: \.showFileExtensions)
            return get(true, key: "ShowFileExtensions")
        }
        set { set(newValue, key: "ShowFileExtensions") }
    }

    var showThumbnails: Bool {
        get { get(true, key: "ShowThumbnails") }
        set { set(newValue, key: "ShowThumbnails") }
    }

    var deleteConfirmationPolicy: DeleteConfirmationPolicies {
        get { get(.always, key: "DeleteConfirmationPolicy") }
        set { set(newValue, key: "DeleteConfirmationPolicy") }
    }

    var selectFilesOnHover: Bool {
        get { get(false, key: "SelectFilesOnHover") }
        set { set(newValue, key: "SelectFilesOnHover") }
    }

    var doubleClickToGoUp: Bool {
        get { get(true, key: "DoubleClickToGoUp") }
        set { set(newValue, key: "DoubleClickToGoUp") }
    }

    var showFileExtensionWarning: Bool {
        get { get(true, key: "ShowFileExtensionWarning") }
        set { set(newValue, key: "ShowFileExtensionWarning") }
    }

    var showCheckboxesWhenSelectingItems: Bool {
        get { get(true, key: "ShowCheckboxesWhenSelectingItems") }
        set { set(newValue, key: "ShowCheckboxesWhenSelectingItems") }
    }

    var sizeUnitFormat: SizeUnitTypes {
        get {
            observation.access(self, keyPath: \.sizeUnitFormat)
            return get(.binaryUnits, key: "SizeUnitFormat")
        }
        set { set(newValue, key: "SizeUnitFormat") }
    }

    var folderAliases: [FolderAliasItem]? {
        get { get(nil, key: "FolderAliases") ?? Self.createDefaultFolderAliases() }
        set { set(newValue, key: "FolderAliases") }
    }

    private func migrateLegacySingleClickSettings() {
        let current = jsonSettingsDatabase.exportSettings()
        guard current["OpenItemsWithOneClick"] != nil || current["OpenFoldersWithOneClick"] != nil else { return }

        jsonSettingsDatabase.update { settings in
            if let files = settings.removeValue(forKey: "OpenItemsWithOneClick") {
                let legacy = try? jsonSettingsSerializer.deserializeFromElement(Bool.self, files)
                let mode: SingleClickOpenMode = legacy == true ? .always : .never
                settings["OpenFilesWithSingleClick"] = try jsonSettingsSerializer.serializeToElement(mode)
            }
            if let folders = settings.removeValue(forKey: "OpenFoldersWithOneClick") {
                let legacy = (try? jsonSettingsSerializer.deserializeFromElement(Int.self, folders)) ?? 0
                if (0...2).contains(legacy) {
                    let foldersMode: SingleClickOpenMode = legacy == 1 ? .always : .never
                    let columnsMode: SingleClickOpenMode = legacy == 2 ? .never : .always
                    settings["OpenFoldersWithSingleClick"] = try jsonSettingsSerializer.serializeToElement(foldersMode)
                    settings["OpenFoldersInColumnsViewWithSingleClick"] = try jsonSettingsSerializer.serializeToElement(columnsMode)
                }
            }
        }
    }

    private static func createDefaultFolderAliases() -> [FolderAliasItem] {
        // macOS: Windows UserDataPaths known folders -> Foundation user directories.
        let directories: [(String, FileManager.SearchPathDirectory)] = [
            ("Desktop", .desktopDirectory),
            ("Documents", .documentDirectory),
            ("Downloads", .downloadsDirectory),
            ("Pictures", .picturesDirectory),
            ("Music", .musicDirectory),
            ("Videos", .moviesDirectory)
        ]
        return directories.compactMap { resourceKey, directory in
            FileManager.default.urls(for: directory, in: .userDomainMask).first.map { url in
                FolderAliasItem(name: resourceKey.getLocalizedResource().localizedLowercase, path: url.path)
            }
        }
    }
}
