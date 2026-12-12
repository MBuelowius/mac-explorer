// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol IInfoPaneSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var isInfoPaneEnabled: Bool { get set }
    var horizontalSizePx: Double { get set }
    var verticalSizePx: Double { get set }
    var mediaVolume: Double { get set }
    var selectedTab: InfoPaneTabs { get set }
}
