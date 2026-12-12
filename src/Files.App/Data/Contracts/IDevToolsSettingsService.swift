// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol IDevToolsSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var openInIDEOption: OpenInIDEOption { get set }
    var idePath: String { get set }
    var ideName: String { get set }
}
