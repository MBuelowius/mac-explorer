// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol IAppSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var showStatusCenterTeachingTip: Bool { get set }
    var showBackgroundRunningNotification: Bool { get set }
    var restoreTabsOnStartup: Bool { get set }
}
