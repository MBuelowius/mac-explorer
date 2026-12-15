// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

final class ResourcesService: IResourcesService {
    let resourcesChanged = PassthroughSubject<Void, Never>()
    private let appearance: any IAppearanceSettingsService
    private let general: any IGeneralSettingsService
    private var subscriptions: [AnyCancellable] = []
    private var colors: [String: NSColor] = [:]
    private var fontFamily: String?
    private var scrollInertia: Bool?

    private static let backgroundResources: [(String, String, KeyPath<any IAppearanceSettingsService, String>)] = [
        ("AppThemeBackgroundColor", "App.Theme.BackgroundBrush", \.appThemeBackgroundColor),
        ("AppThemeAddressBarBackgroundColor", "App.Theme.AddressBar.BackgroundBrush", \.appThemeAddressBarBackgroundColor),
        ("AppThemeToolbarBackgroundColor", "App.Theme.Toolbar.BackgroundBrush", \.appThemeToolbarBackgroundColor),
        ("AppThemeSidebarBackgroundColor", "App.Theme.Sidebar.BackgroundBrush", \.appThemeSidebarBackgroundColor),
        ("AppThemeFileAreaBackgroundColor", "App.Theme.FileArea.BackgroundBrush", \.appThemeFileAreaBackgroundColor),
        ("AppThemeFileAreaSecondaryBackgroundColor", "App.Theme.FileArea.SecondaryBackgroundBrush", \.appThemeFileAreaSecondaryBackgroundColor),
        ("AppThemeInfoPaneBackgroundColor", "App.Theme.InfoPane.BackgroundBrush", \.appThemeInfoPaneBackgroundColor)
    ]

    init(appearance: any IAppearanceSettingsService, general: any IGeneralSettingsService) {
        self.appearance = appearance
        self.general = general
        subscriptions = [
            appearance.propertyChanged.sink { [weak self] key in
                guard let self else { return }
                if let resource = Self.backgroundResources.first(where: { $0.0 == key }) {
                    colors.removeValue(forKey: resource.1)
                } else if key == "AppThemeFontFamily" {
                    fontFamily = nil
                } else { return }
                applyResources()
            },
            general.propertyChanged.sink { [weak self] key in
                guard key == "EnableSmoothScrolling", let self else { return }
                scrollInertia = nil
                applyResources()
            }
        ]
    }

    var contentControlThemeFontFamily: String { fontFamily ?? appearance.appThemeFontFamily }
    var scrollInertiaEnabled: Bool { scrollInertia ?? general.enableSmoothScrolling }

    // macOS: mutable XAML resources -> AppKit color overrides with change notifications for consumers.
    func color(for key: String) -> NSColor? { customColor(for: key) ?? App.themeResources[key] }

    // macOS: the native surfaces replace upstream's default brushes, so views paint an App.Theme colour only when the
    // user set one, over their material; nil keeps the native surface.
    func customColor(for key: String) -> NSColor? {
        let resource = key == "TabViewItemHeaderBackgroundSelected" ? "App.Theme.AddressBar.BackgroundBrush" : key
        if let color = colors[resource] { return color }
        guard let keyPath = Self.backgroundResources.first(where: { $0.1 == resource })?.2 else { return nil }
        return NSColor(argbHexString: appearance[keyPath: keyPath])
    }

    func applyResources() { resourcesChanged.send(()) }

    func setAppThemeBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.BackgroundBrush") }
    func setAppThemeAddressBarBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.AddressBar.BackgroundBrush") }
    func setAppThemeToolbarBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.Toolbar.BackgroundBrush") }
    func setAppThemeSidebarBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.Sidebar.BackgroundBrush") }
    func setAppThemeFileAreaBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.FileArea.BackgroundBrush") }
    func setAppThemeFileAreaSecondaryBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.FileArea.SecondaryBackgroundBrush") }
    func setAppThemeInfoPaneBackgroundColor(_ color: NSColor) { setColor(color, for: "App.Theme.InfoPane.BackgroundBrush") }

    func setAppThemeFontFamily(_ family: String) {
        fontFamily = family
        applyResources()
    }

    func setScrollInertiaEnabled(_ enabled: Bool) {
        scrollInertia = enabled
        applyResources()
    }

    private func setColor(_ color: NSColor, for key: String) {
        colors[key] = color
        applyResources()
    }
}
