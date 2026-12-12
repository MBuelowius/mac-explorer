// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

enum AppThemeMode: String, CaseIterable {
    case system = "Default", light = "Light", dark = "Dark"
}

@MainActor
protocol IAppThemeModeService: AnyObject {
    var appThemeModeChanged: PassthroughSubject<Void, Never> { get }
    var appThemeMode: AppThemeMode { get set }
    var defaultAccentColor: NSColor { get }
    func applyResources()
    func setAppThemeMode(window: NSWindow?, rootTheme: AppThemeMode?, callThemeModeChangedEvent: Bool)
}
