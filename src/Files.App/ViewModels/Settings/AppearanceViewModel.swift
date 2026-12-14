// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls
import UniformTypeIdentifiers

@MainActor
final class AppearanceViewModel {
    // The AppearanceSettingsService default for AppThemeFontFamily, which upstream keeps in Constants.Appearance.
    static let standardFont = NSFont.systemFont(ofSize: NSFont.systemFontSize).familyName ?? "System Font"

    let propertyChanged = PassthroughSubject<String, Never>()
    private let userSettingsService: any IUserSettingsService
    private let appThemeModeService: any IAppThemeModeService
    private let commandManager: any ICommandManager
    private var settings: any IAppearanceSettingsService { userSettingsService.appearanceSettingsService }
    private var subscriptions: Set<AnyCancellable> = []

    let themes = ["UseSystemSetting", "LightTheme", "DarkTheme"].map { $0.getLocalizedResource() }
    // macOS: BackdropMaterialTypes is left out (#19): Mica and Acrylic are Windows compositor materials.
    // Upstream's Dictionary<K, string> keeps insertion order; Swift's does not, so the options are ordered pairs.
    let imageStretchTypes = localized([(Stretch.none, "None"), (.fill, "Fill"), (.uniform, "Uniform"), (.uniformToFill, "UniformToFill")])
    let imageVerticalAlignmentTypes = localized([(VerticalAlignment.top, "Top"), (.center, "Center"), (.bottom, "Bottom")])
    let imageHorizontalAlignmentTypes = localized([(HorizontalAlignment.left, "Left"), (.center, "Center"), (.right, "Right")])
    let statusCenterVisibilityOptions = localized([
        (StatusCenterVisibility.always, "Always"), (.duringOngoingFileOperations, "DuringOngoingFileOperations")
    ])
    let statusBarItemCountFormats = [
        StatusBarItemCountFormatItem(label: "TotalCount".getLocalizedResource(), sample: "12 \("Items".getLocalizedFormatResource(12))"),
        StatusBarItemCountFormatItem(label: "SeparateFileAndFolderCounts".getLocalizedResource(),
                                     sample: "PropertiesFilesAndFoldersCountString".getLocalizedFormatResource([8, 4]))
    ]
    private(set) var appThemeFontFamilyOptions: [(String, String)] = []
    private(set) var appThemeResources = AppThemeResourceFactory.appThemeResources

    init(userSettingsService: any IUserSettingsService = Ioc.default.getRequiredService(IUserSettingsService.self),
         appThemeModeService: any IAppThemeModeService = Ioc.default.getRequiredService(IAppThemeModeService.self),
         commandManager: any ICommandManager = Ioc.default.getRequiredService(ICommandManager.self)) {
        self.userSettingsService = userSettingsService
        self.appThemeModeService = appThemeModeService
        self.commandManager = commandManager
        loadAppThemeFontFamilyOptions()
        updateSelectedResource()
        appThemeModeService.appThemeModeChanged.sink { [weak self] in
            self?.propertyChanged.send("SelectedThemeIndex")
        }.store(in: &subscriptions)
        userSettingsService.appearanceSettingsService.propertyChanged.sink { [weak self] key in
            if key == "AppThemeBackgroundColor" { self?.updateSelectedResource() }
            self?.propertyChanged.send(key)
        }.store(in: &subscriptions)
    }

    func selectBackgroundImage() {
        // macOS: the Win32 picker's filter list -> the same formats as content types. Without a client GUID,
        // NSOpenPanel already reopens at the last browsed folder.
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.bmp, .jpeg, .gif, .tiff, .png, .heic, .heif, .webP]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appThemeBackgroundImageSource = url.path
    }

    func removeBackgroundImage() { appThemeBackgroundImageSource = "" }

    func customizeToolbar() { App.execute(commandManager.customizeToolbar, in: nil) }

    private func loadAppThemeFontFamilyOptions() {
        var seen = Set<String>()
        let installed = NSFontManager.shared.availableFontFamilies
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0.lowercased()).inserted }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        appThemeFontFamilyOptions = [(Self.standardFont, "Default".getLocalizedResource())] + installed.map { ($0, $0) }
        let selected = settings.appThemeFontFamily
        if !selected.isEmpty, !appThemeFontFamilyOptions.contains(where: { $0.0 == selected }) {
            appThemeFontFamilyOptions.append((selected, selected))
        }
    }

    // Adds a Custom tile for a colour no preset has, replacing the previous one.
    private func updateSelectedResource() {
        let themeBackgroundColor = appThemeBackgroundColor
        guard !appThemeResources.contains(where: { $0.backgroundColor == themeBackgroundColor }) else { return }
        let custom = "Custom".getLocalizedResource()
        if appThemeResources.last?.name == custom { appThemeResources.removeLast() }
        appThemeResources.append(AppThemeResourceItem(name: custom, backgroundColor: themeBackgroundColor))
    }

    var selectedAppThemeResources: AppThemeResourceItem {
        get { appThemeResources.first { $0.backgroundColor == appThemeBackgroundColor } ?? appThemeResources[0] }
        set { appThemeBackgroundColor = newValue.backgroundColor }
    }

    // ElementTheme order: Default, Light, Dark, as AppThemeMode.allCases.
    var selectedThemeIndex: Int {
        get { AppThemeMode.allCases.firstIndex(of: appThemeModeService.appThemeMode) ?? 0 }
        set { appThemeModeService.appThemeMode = AppThemeMode.allCases[newValue] }
    }

    // ResourcesService re-reads AppThemeBackgroundColor and AppThemeFontFamily when the settings change, which is
    // what upstream's explicit SetAppThemeBackgroundColor/SetAppThemeFontFamily and ApplyResources calls do.
    var appThemeBackgroundColor: String {
        get { settings.appThemeBackgroundColor }
        set { settings.appThemeBackgroundColor = newValue }
    }

    var appThemeFontFamily: String {
        get { settings.appThemeFontFamily }
        set { settings.appThemeFontFamily = newValue }
    }

    var selectedAppThemeFontFamilyOption: String {
        get { appThemeFontFamilyOptions.first { $0.0 == appThemeFontFamily }?.1 ?? appThemeFontFamilyOptions[0].1 }
        set { if let key = appThemeFontFamilyOptions.first(where: { $0.1 == newValue })?.0 { appThemeFontFamily = key } }
    }

    var appThemeBackgroundImageSource: String {
        get { settings.appThemeBackgroundImageSource }
        set { settings.appThemeBackgroundImageSource = newValue }
    }

    var selectedImageStretchType: String {
        get { imageStretchTypes.first { $0.0 == settings.appThemeBackgroundImageFit }?.1 ?? "" }
        set { if let key = imageStretchTypes.first(where: { $0.1 == newValue })?.0 { settings.appThemeBackgroundImageFit = key } }
    }

    var appThemeBackgroundImageOpacity: Float {
        get { settings.appThemeBackgroundImageOpacity }
        set { settings.appThemeBackgroundImageOpacity = newValue }
    }

    var selectedImageVerticalAlignmentType: String {
        get { imageVerticalAlignmentTypes.first { $0.0 == settings.appThemeBackgroundImageVerticalAlignment }?.1 ?? "" }
        set {
            if let key = imageVerticalAlignmentTypes.first(where: { $0.1 == newValue })?.0 {
                settings.appThemeBackgroundImageVerticalAlignment = key
            }
        }
    }

    var selectedImageHorizontalAlignmentType: String {
        get { imageHorizontalAlignmentTypes.first { $0.0 == settings.appThemeBackgroundImageHorizontalAlignment }?.1 ?? "" }
        set {
            if let key = imageHorizontalAlignmentTypes.first(where: { $0.1 == newValue })?.0 {
                settings.appThemeBackgroundImageHorizontalAlignment = key
            }
        }
    }

    var showToolbar: Bool {
        get { settings.showToolbar }
        set { settings.showToolbar = newValue }
    }

    var showStatusBar: Bool {
        get { settings.showStatusBar }
        set { settings.showStatusBar = newValue }
    }

    var showTabActions: Bool {
        get { settings.showTabActions }
        set { settings.showTabActions = newValue }
    }

    var showShelfPaneToggleButton: Bool {
        get { settings.showShelfPaneToggleButton }
        set { settings.showShelfPaneToggleButton = newValue }
    }

    var selectedStatusBarItemCountFormatIndex: Int {
        get { settings.statusBarItemCountFormat.rawValue }
        set { if let format = StatusBarItemCountFormat(rawValue: newValue) { settings.statusBarItemCountFormat = format } }
    }

    var selectedStatusCenterVisibilityOption: String {
        get { statusCenterVisibilityOptions.first { $0.0 == settings.statusCenterVisibility }?.1 ?? "" }
        set { if let key = statusCenterVisibilityOptions.first(where: { $0.1 == newValue })?.0 { settings.statusCenterVisibility = key } }
    }
}

private func localized<Key>(_ options: [(Key, String)]) -> [(Key, String)] {
    options.map { ($0.0, $0.1.getLocalizedResource()) }
}

struct StatusBarItemCountFormatItem {
    let label: String
    let sample: String
}

extension NSColor {
    // Windows.UI.Color.ToString() form, #AARRGGBB, which the theme presets compare against.
    var argbHexString: String {
        let color = usingColorSpace(.sRGB) ?? self
        let components = [color.alphaComponent, color.redComponent, color.greenComponent, color.blueComponent]
        return "#" + components.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }

    convenience init?(argbHexString value: String) {
        let hex = value.dropFirst()
        guard value.hasPrefix("#"), [6, 8].contains(hex.count), let argb = UInt32(hex, radix: 16) else { return nil }
        self.init(argb: hex.count == 6 ? argb | 0xFF00_0000 : argb)
    }
}
