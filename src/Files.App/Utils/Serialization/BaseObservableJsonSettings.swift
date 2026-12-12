// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
class BaseObservableJsonSettings: BaseJsonSettings {
    let propertyChanged = PassthroughSubject<String, Never>()

    override func onSharedSettingChanged(_ name: String) {
        propertyChanged.send(name)
    }
}
