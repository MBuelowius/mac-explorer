// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

final class AppThemeModeService: IAppThemeModeService {
    let appThemeModeChanged = PassthroughSubject<Void, Never>()
    private let settings: any IAppearanceSettingsService
    private var settingChanges: AnyCancellable?
    private var effectiveAppearance: NSKeyValueObservation?

    init(settings: any IAppearanceSettingsService, application: NSApplication? = NSApp) {
        self.settings = settings
        self.application = application
        applyResources()
        settingChanges = settings.propertyChanged.sink { [weak self] key in
            if key == "AppThemeMode" { self?.applyResources() }
        }
        effectiveAppearance = application?.observe(\.effectiveAppearance, options: [.old, .new]) { [weak self] _, change in
            guard change.oldValue != change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self, appThemeMode == .system else { return }
                appThemeModeChanged.send(())
            }
        }
    }

    private weak var application: NSApplication?

    var appThemeMode: AppThemeMode {
        get { AppThemeMode(rawValue: settings.appThemeMode) ?? .system }
        set { settings.appThemeMode = newValue.rawValue }
    }

    var defaultAccentColor: NSColor { .controlAccentColor }

    func applyResources() {
        setAppThemeMode(window: nil, rootTheme: nil, callThemeModeChangedEvent: true)
    }

    // macOS: WinUI ElementTheme and title-bar styling -> AppKit application or window appearance.
    func setAppThemeMode(window: NSWindow?, rootTheme: AppThemeMode?, callThemeModeChangedEvent: Bool) {
        let appearance: NSAppearance? = switch rootTheme ?? appThemeMode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        if let window {
            window.appearance = appearance
        } else {
            application?.appearance = appearance
        }
        if callThemeModeChangedEvent { appThemeModeChanged.send(()) }
    }
}
