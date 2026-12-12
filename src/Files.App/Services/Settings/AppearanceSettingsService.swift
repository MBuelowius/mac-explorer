// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class AppearanceSettingsService: BaseObservableJsonSettings, IAppearanceSettingsService {
    var sidebarWidth: Double {
        get { get(min(max(get(255.0, key: "SidebarWidth"), 180), 500), key: "SidebarWidth") }
        set { set(newValue, key: "SidebarWidth") }
    }

    var isSidebarOpen: Bool {
        get { get(true, key: "IsSidebarOpen") }
        set { set(newValue, key: "IsSidebarOpen") }
    }

    var appThemeMode: String {
        get { get("Default", key: "AppThemeMode") }
        set { set(newValue, key: "AppThemeMode") }
    }

    var appThemeBackgroundColor: String {
        get { get("#00000000", key: "AppThemeBackgroundColor") }
        set { set(newValue, key: "AppThemeBackgroundColor") }
    }

    var appThemeAddressBarBackgroundColor: String {
        get { get("", key: "AppThemeAddressBarBackgroundColor") }
        set { set(newValue, key: "AppThemeAddressBarBackgroundColor") }
    }

    var appThemeToolbarBackgroundColor: String {
        get { get("", key: "AppThemeToolbarBackgroundColor") }
        set { set(newValue, key: "AppThemeToolbarBackgroundColor") }
    }

    var appThemeSidebarBackgroundColor: String {
        get { get("", key: "AppThemeSidebarBackgroundColor") }
        set { set(newValue, key: "AppThemeSidebarBackgroundColor") }
    }

    var appThemeFileAreaBackgroundColor: String {
        get { get("", key: "AppThemeFileAreaBackgroundColor") }
        set { set(newValue, key: "AppThemeFileAreaBackgroundColor") }
    }

    var appThemeFileAreaSecondaryBackgroundColor: String {
        get { get("", key: "AppThemeFileAreaSecondaryBackgroundColor") }
        set { set(newValue, key: "AppThemeFileAreaSecondaryBackgroundColor") }
    }

    var appThemeInfoPaneBackgroundColor: String {
        get { get("", key: "AppThemeInfoPaneBackgroundColor") }
        set { set(newValue, key: "AppThemeInfoPaneBackgroundColor") }
    }

    // macOS: the Windows system font -> the AppKit system font family.
    var appThemeFontFamily: String {
        get { get(NSFont.systemFont(ofSize: NSFont.systemFontSize).familyName ?? "System Font", key: "AppThemeFontFamily") }
        set { set(newValue, key: "AppThemeFontFamily") }
    }

    var appThemeBackdropMaterial: BackdropMaterialType {
        get { get(.micaAlt, key: "AppThemeBackdropMaterial") }
        set { set(newValue, key: "AppThemeBackdropMaterial") }
    }

    var appThemeBackgroundImageSource: String {
        get { get("", key: "AppThemeBackgroundImageSource") }
        set { set(newValue, key: "AppThemeBackgroundImageSource") }
    }

    var appThemeBackgroundImageFit: Stretch {
        get { get(.uniformToFill, key: "AppThemeBackgroundImageFit") }
        set { set(newValue, key: "AppThemeBackgroundImageFit") }
    }

    var appThemeBackgroundImageOpacity: Float {
        get { get(1, key: "AppThemeBackgroundImageOpacity") }
        set { set(newValue, key: "AppThemeBackgroundImageOpacity") }
    }

    var appThemeBackgroundImageVerticalAlignment: VerticalAlignment {
        get { get(.center, key: "AppThemeBackgroundImageVerticalAlignment") }
        set { set(newValue, key: "AppThemeBackgroundImageVerticalAlignment") }
    }

    var appThemeBackgroundImageHorizontalAlignment: HorizontalAlignment {
        get { get(.center, key: "AppThemeBackgroundImageHorizontalAlignment") }
        set { set(newValue, key: "AppThemeBackgroundImageHorizontalAlignment") }
    }

    var showToolbar: Bool {
        get { get(true, key: "ShowToolbar") }
        set { set(newValue, key: "ShowToolbar") }
    }

    var showStatusBar: Bool {
        get { get(true, key: "ShowStatusBar") }
        set { set(newValue, key: "ShowStatusBar") }
    }

    var statusBarItemCountFormat: StatusBarItemCountFormat {
        get { get(.total, key: "StatusBarItemCountFormat") }
        set { set(newValue, key: "StatusBarItemCountFormat") }
    }

    var showTabActions: Bool {
        get { get(true, key: "ShowTabActions") }
        set { set(newValue, key: "ShowTabActions") }
    }

    var showShelfPaneToggleButton: Bool {
        get { get(false, key: "ShowShelfPaneToggleButton") }
        set { set(newValue, key: "ShowShelfPaneToggleButton") }
    }

    var statusCenterVisibility: StatusCenterVisibility {
        get { get(.always, key: "StatusCenterVisibility") }
        set { set(newValue, key: "StatusCenterVisibility") }
    }

    var customToolbarItems: [String: [ToolbarItemSettingsEntry]]? {
        get { get(nil, key: "CustomToolbarItems") }
        set { set(newValue, key: "CustomToolbarItems") }
    }

    var lastKnownToolbarDefaults: [String: [String]]? {
        get { get(nil, key: "LastKnownToolbarDefaults") }
        set { set(newValue, key: "LastKnownToolbarDefaults") }
    }
}
