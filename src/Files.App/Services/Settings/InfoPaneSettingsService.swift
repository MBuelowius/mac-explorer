// Copyright (c) Files Community
// Licensed under the MIT License.


@MainActor
final class InfoPaneSettingsService: BaseObservableJsonSettings, IInfoPaneSettingsService {
    var isInfoPaneEnabled: Bool {
        get { get(false, key: "IsInfoPaneEnabled") }
        set { set(newValue, key: "IsInfoPaneEnabled") }
    }

    var horizontalSizePx: Double {
        get { max(100, get(300, key: "HorizontalSizePx")) }
        set { set(max(100, newValue), key: "HorizontalSizePx") }
    }

    var verticalSizePx: Double {
        get { max(100, get(250, key: "VerticalSizePx")) }
        set { set(max(100, newValue), key: "VerticalSizePx") }
    }

    var mediaVolume: Double {
        get { min(max(get(1, key: "MediaVolume"), 0), 1) }
        set { set(max(0, min(newValue, 1)), key: "MediaVolume") }
    }

    var selectedTab: InfoPaneTabs {
        get { get(.details, key: "SelectedTab") }
        set { set(newValue, key: "SelectedTab") }
    }
}
