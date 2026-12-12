// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
enum AppLifecycleHelper {
    @discardableResult
    static func configureHost(
        ioc: Ioc = .default,
        directory: URL = ServerSettingsDatabase.settingsDirectory
    ) -> Ioc {
        let userSettings = UserSettingsService(directory: directory, ioc: ioc)
        let context = userSettings.getSharingContext()

        ioc.register(IUserSettingsService.self, userSettings)
        ioc.register(IAppearanceSettingsService.self, AppearanceSettingsService(sharingContext: context))
        ioc.register(IGeneralSettingsService.self, GeneralSettingsService(sharingContext: context))
        ioc.register(IFoldersSettingsService.self, FoldersSettingsService(sharingContext: context))
        ioc.register(IDevToolsSettingsService.self, DevToolsSettingsService(sharingContext: context))
        ioc.register(IApplicationSettingsService.self, ApplicationSettingsService(sharingContext: context))
        ioc.register(IInfoPaneSettingsService.self, InfoPaneSettingsService(sharingContext: context))
        ioc.register(ILayoutSettingsService.self, LayoutSettingsService(sharingContext: context))
        ioc.register(IAppSettingsService.self, AppSettingsService(sharingContext: context))
        ioc.register(IActionsSettingsService.self, ActionsSettingsService(sharingContext: context))
        ioc.register(IFileTagsSettingsService.self, FileTagsSettingsService(directory: directory))
        return ioc
    }
}
