// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol IAppearanceSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var sidebarWidth: Double { get set }
    var isSidebarOpen: Bool { get set }
    var appThemeMode: String { get set }
    var appThemeBackgroundColor: String { get set }
    var appThemeAddressBarBackgroundColor: String { get set }
    var appThemeToolbarBackgroundColor: String { get set }
    var appThemeSidebarBackgroundColor: String { get set }
    var appThemeFileAreaBackgroundColor: String { get set }
    var appThemeFileAreaSecondaryBackgroundColor: String { get set }
    var appThemeInfoPaneBackgroundColor: String { get set }
    var appThemeFontFamily: String { get set }
    var appThemeBackdropMaterial: BackdropMaterialType { get set }
    var appThemeBackgroundImageSource: String { get set }
    var appThemeBackgroundImageFit: Stretch { get set }
    var appThemeBackgroundImageOpacity: Float { get set }
    var appThemeBackgroundImageVerticalAlignment: VerticalAlignment { get set }
    var appThemeBackgroundImageHorizontalAlignment: HorizontalAlignment { get set }
    var showToolbar: Bool { get set }
    var showStatusBar: Bool { get set }
    var statusBarItemCountFormat: StatusBarItemCountFormat { get set }
    var showTabActions: Bool { get set }
    var showShelfPaneToggleButton: Bool { get set }
    var statusCenterVisibility: StatusCenterVisibility { get set }
    var customToolbarItems: [String: [ToolbarItemSettingsEntry]]? { get set }
    var lastKnownToolbarDefaults: [String: [String]]? { get set }
}
