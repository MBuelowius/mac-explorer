// Copyright (c) Files Community
// Licensed under the MIT License.


@MainActor
final class ActionsSettingsService: BaseObservableJsonSettings, IActionsSettingsService {
    var actionsV2: [ActionWithParameterItem]? {
        get { get(nil, key: "ActionsV2") }
        set { set(newValue, key: "ActionsV2") }
    }
}
