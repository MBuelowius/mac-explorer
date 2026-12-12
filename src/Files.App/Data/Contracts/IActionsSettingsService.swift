// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import Observation

@MainActor
protocol IActionsSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var actionsV2: [ActionWithParameterItem]? { get set }
}
