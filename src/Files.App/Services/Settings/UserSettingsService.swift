// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
final class UserSettingsService: BaseJsonSettings, IUserSettingsService {
    private unowned let ioc: Ioc

    var generalSettingsService: any IGeneralSettingsService { ioc.getRequiredService(IGeneralSettingsService.self) }
    var foldersSettingsService: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }
    var appearanceSettingsService: any IAppearanceSettingsService { ioc.getRequiredService(IAppearanceSettingsService.self) }
    var applicationSettingsService: any IApplicationSettingsService { ioc.getRequiredService(IApplicationSettingsService.self) }
    var infoPaneSettingsService: any IInfoPaneSettingsService { ioc.getRequiredService(IInfoPaneSettingsService.self) }
    var layoutSettingsService: any ILayoutSettingsService { ioc.getRequiredService(ILayoutSettingsService.self) }
    var appSettingsService: any IAppSettingsService { ioc.getRequiredService(IAppSettingsService.self) }

    init(directory: URL, ioc: Ioc) {
        self.ioc = ioc
        super.init(database: ServerSettingsDatabase(fileName: "user_settings.json", directory: directory))
    }

    override func exportSettings() -> Any {
        var export = jsonSettingsDatabase.exportSettings()
        for key in [
            "LastSessionTabList", "LastSessionSelectedTabIndex", "LastCrashedTabList",
            "PathHistoryList", "PreviousSearchQueriesList", "PreviousArchiveExtractionLocations"
        ] {
            export.removeValue(forKey: key)
        }
        guard let data = try? jsonSettingsSerializer.encodeObject(export) else { return false }
        return String(decoding: data, as: UTF8.self)
    }

    override func importSettings(_ input: Any) -> Bool {
        let values: [String: JSONElement]
        switch input {
        case let json as String:
            guard let decoded = try? jsonSettingsSerializer.decodeObject(Data(json.utf8)) else { return false }
            values = decoded
        case let elements as [String: JSONElement]:
            values = elements
        case let objects as [String: Any?]:
            let object = objects.mapValues { $0 ?? NSNull() }
            guard JSONSerialization.isValidJSONObject(object),
                  let data = try? JSONSerialization.data(withJSONObject: object),
                  let decoded = try? jsonSettingsSerializer.decodeObject(data) else { return false }
            values = decoded
        default:
            return false
        }
        return !values.isEmpty && super.importSettings(values)
    }
}
