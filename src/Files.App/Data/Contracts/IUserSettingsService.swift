// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IUserSettingsService: IBaseSettingsService {
    var onSettingChangedEvent: PassthroughSubject<SettingChangedEventArgs, Never> { get }

    func importSettings(_ input: Any) -> Bool
    func exportSettings() -> Any

    var generalSettingsService: any IGeneralSettingsService { get }
    var foldersSettingsService: any IFoldersSettingsService { get }
    var appearanceSettingsService: any IAppearanceSettingsService { get }
    var applicationSettingsService: any IApplicationSettingsService { get }
    var infoPaneSettingsService: any IInfoPaneSettingsService { get }
    var layoutSettingsService: any ILayoutSettingsService { get }
    var appSettingsService: any IAppSettingsService { get }
}
