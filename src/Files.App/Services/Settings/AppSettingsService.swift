// Copyright (c) Files Community
// Licensed under the MIT License.


@MainActor
final class AppSettingsService: BaseObservableJsonSettings, IAppSettingsService {
    var showStatusCenterTeachingTip: Bool {
        get { get(true, key: "ShowStatusCenterTeachingTip") }
        set { set(newValue, key: "ShowStatusCenterTeachingTip") }
    }

    var showBackgroundRunningNotification: Bool {
        get { get(true, key: "ShowBackgroundRunningNotification") }
        set { set(newValue, key: "ShowBackgroundRunningNotification") }
    }

    var restoreTabsOnStartup: Bool {
        get { get(false, key: "RestoreTabsOnStartup") }
        set { set(newValue, key: "RestoreTabsOnStartup") }
    }
}
