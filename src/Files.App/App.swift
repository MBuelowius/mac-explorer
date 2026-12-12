// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var mainWindows: [ObjectIdentifier: MainWindow] = [:]
    private static let applicationName = "MacOS.ApplicationName".getLocalizedResource()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = AppLifecycleHelper.configureHost()
        _ = host.getRequiredService(IAppThemeModeService.self)
        // macOS: OnLaunched creates and activates the WinUI window -> the AppKit delegate installs menus and opens the first window.
        installMenu(in: NSApplication.shared)
        newWindow(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let window = mainWindows.values.first, !hasVisibleWindows {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        } else if mainWindows.isEmpty {
            newWindow(nil)
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? MainWindow {
            mainWindows.removeValue(forKey: ObjectIdentifier(window))
        }
    }

    @objc private func newWindow(_ sender: Any?) {
        let window = MainWindow()
        if mainWindows.isEmpty {
            // macOS: WindowEx persists window placement -> AppKit saves the first window's frame by name.
            window.setFrameUsingName("MainWindow")
            window.setFrameAutosaveName("MainWindow")
        } else {
            window.cascadeTopLeft(from: .zero)
        }
        mainWindows[ObjectIdentifier(window)] = window
        window.delegate = self
        window.makeKeyAndOrderFront(sender)
    }

    @objc private func showAbout(_ sender: Any?) {
        // macOS: Files credits live in the About settings page -> AppKit's standard About panel.
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: Self.applicationName,
            .credits: NSAttributedString(string: "MacOS.AboutCredits".getLocalizedResource())
        ])
    }

    private func installMenu(in application: NSApplication) {
        // macOS: WinUI commands and Settings live in the window -> AppKit's application, File, Edit and Window menus.
        let menuBar = NSMenu()
        let applicationMenu = NSMenu(title: Self.applicationName)
        let fileMenu = NSMenu(title: "File".getLocalizedResource())
        let editMenu = NSMenu(title: "Edit".getLocalizedResource())
        let windowMenu = NSMenu(title: "Window".getLocalizedResource())

        for menu in [applicationMenu, fileMenu, editMenu, windowMenu] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            menuBar.addItem(item)
        }

        let about = applicationMenu.addItem(
            withTitle: String(format: "MacOS.AboutApplication".getLocalizedResource(), Self.applicationName),
            action: #selector(showAbout(_:)),
            keyEquivalent: ""
        )
        about.target = self
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(
            withTitle: "Settings".getLocalizedResource(),
            action: nil,
            keyEquivalent: ","
        ).isEnabled = false
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(
            withTitle: String(format: "MacOS.QuitApplication".getLocalizedResource(), Self.applicationName),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ).target = application

        // macOS: Files uses Ctrl-based window and tab commands -> the File menu uses Cmd-N, Cmd-T and Cmd-W.
        fileMenu.addItem(
            withTitle: "NewWindow".getLocalizedResource(),
            action: #selector(newWindow(_:)),
            keyEquivalent: "n"
        ).target = self
        fileMenu.addItem(
            withTitle: "NewTab".getLocalizedResource(),
            action: nil,
            keyEquivalent: "t"
        ).isEnabled = false
        fileMenu.addItem(
            withTitle: "CloseTab".getLocalizedResource(),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )

        editMenu.addItem(
            withTitle: "Undo".getLocalizedResource(),
            action: Selector(("undo:")),
            keyEquivalent: "z"
        )
        editMenu.addItem(
            withTitle: "Redo".getLocalizedResource(),
            action: Selector(("redo:")),
            keyEquivalent: "z"
        ).keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut".getLocalizedResource(), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy".getLocalizedResource(), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste".getLocalizedResource(), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: "SelectAll".getLocalizedResource(),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )

        windowMenu.addItem(
            withTitle: "MacOS.Minimize".getLocalizedResource(),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "MacOS.Zoom".getLocalizedResource(),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: ""
        )
        windowMenu.addItem(.separator())
        windowMenu.addItem(
            withTitle: "MacOS.BringAllToFront".getLocalizedResource(),
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        ).target = application

        application.mainMenu = menuBar
        application.windowsMenu = windowMenu
    }
}

extension App {
    struct ThemeColors {
        let light: NSColor
        let dark: NSColor
        let highContrast: NSColor

        init(_ light: UInt32, _ dark: UInt32, highContrast: NSColor = .clear) {
            self.light = NSColor(argb: light)
            self.dark = NSColor(argb: dark)
            self.highContrast = highContrast
        }

        func color(in appearance: NSAppearance) -> NSColor {
            // macOS: WinUI's Light, Dark and HighContrast dictionaries -> AppKit appearance variants and system contrast colors.
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua
            ])
            switch match {
            case .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua:
                return highContrast
            case .darkAqua:
                return dark
            default:
                return light
            }
        }
    }

    // https://github.com/microsoft/microsoft-ui-xaml/blob/main/controls/dev/CommonStyles/Common_themeresources_any.xaml
    static let themeResources: [String: NSColor] = {
        let micaLayer = ThemeColors(0xB3FFFFFF, 0x733A3A3A)
        let cardSecondary = ThemeColors(0x80F6F6F6, 0x08FFFFFF)
        let attention = ThemeColors(0xFF0070CB, 0xFF50C0FF, highContrast: NSColor(argb: 0xFF50C0FF))
        let window = NSColor.windowBackgroundColor
        let highlight = NSColor.selectedContentBackgroundColor

        let colors: [String: ThemeColors] = [
            "WindowCaptionBackground": ThemeColors(0, 0),
            "WindowCaptionBackgroundDisabled": ThemeColors(0, 0),
            "App.Theme.BackgroundBrush": ThemeColors(0, 0),
            "App.Theme.AddressBar.BackgroundBrush": micaLayer,
            "App.Theme.Toolbar.BackgroundBrush": cardSecondary,
            "App.Theme.Sidebar.BackgroundBrush": cardSecondary,
            "App.Theme.FileArea.BackgroundBrush": ThemeColors(0xC0FCFCFC, 0x0DFFFFFF),
            "App.Theme.FileArea.SecondaryBackgroundBrush": cardSecondary,
            "App.Theme.InfoPane.BackgroundBrush": cardSecondary,
            "TabViewItemHeaderBackground": ThemeColors(0x00FFFFFF, 0x00FFFFFF, highContrast: window),
            "TabViewItemHeaderBackgroundSelected": ThemeColors(0xB3FFFFFF, 0x733A3A3A, highContrast: highlight),
            "TabViewItemHeaderBackgroundPressed": ThemeColors(0x06000000, 0x0AFFFFFF, highContrast: highlight),
            "TabViewItemHeaderBackgroundPointerOver": ThemeColors(0x09000000, 0x0FFFFFFF, highContrast: highlight),
            "App.Theme.FillColorAttention": attention,
            "App.Theme.FillColorAttentionBrush": attention,
            "App.Theme.CardBackgroundFillColorTertiaryBrush": ThemeColors(0xFFFFFFFF, 0x12FFFFFF, highContrast: window),
            "App.Theme.IconBaseColor": ThemeColors(0xDB202020, 0xD8F0F0F0, highContrast: .labelColor),
            "App.Theme.IconBaseBrush": ThemeColors(0xDB202020, 0xD8F0F0F0, highContrast: .labelColor),
            "LayerFillColorDefaultBrush": ThemeColors(0x80FFFFFF, 0x4C3A3A3A, highContrast: window),
            "SolidBackgroundFillColorBaseBrush": ThemeColors(0xFFF3F3F3, 0xFF202020, highContrast: window),
            "DividerStrokeColorDefaultBrush": ThemeColors(0x0F000000, 0x15FFFFFF, highContrast: .separatorColor),
            "CardStrokeColorDefaultBrush": ThemeColors(0x0F000000, 0x19000000, highContrast: .separatorColor),
            "TextFillColorSecondaryBrush": ThemeColors(0x9E000000, 0xC5FFFFFF, highContrast: .labelColor)
        ]
        return Dictionary(uniqueKeysWithValues: colors.map { key, colors in
            (key, NSColor(name: NSColor.Name(key)) { appearance in
                colors.color(in: appearance)
            })
        })
    }()

    static func brush(_ name: String) -> NSColor {
        guard let color = themeResources[name] else {
            preconditionFailure("Missing theme resource \(name)")
        }
        return color
    }
}

extension NSColor {
    convenience init(argb: UInt32) {
        self.init(
            srgbRed: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}

extension NSView {
    func fill(with child: NSView, insets: NSEdgeInsets = .init()) {
        addSubview(child)
        child.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom)
        ])
    }
}

final class ShellSurface: NSView {
    private let fillColor: NSColor
    private let underlay: NSColor?
    private let strokeColor: NSColor?
    private let cornerRadius: CGFloat

    init(
        fillColor: NSColor,
        underlay: NSColor? = nil,
        strokeColor: NSColor? = nil,
        cornerRadius: CGFloat = 0
    ) {
        self.fillColor = fillColor
        self.underlay = underlay
        self.strokeColor = strokeColor
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let path = NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius)
        if let underlay {
            underlay.setFill()
            path.fill()
        }
        fillColor.setFill()
        path.fill()

        if let strokeColor {
            strokeColor.setStroke()
            let lineWidth = 1 / (window?.backingScaleFactor ?? 1)
            let border = NSBezierPath(
                roundedRect: bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
                xRadius: cornerRadius,
                yRadius: cornerRadius
            )
            border.lineWidth = lineWidth
            border.stroke()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class ShellButton: NSButton {
    init(resourceKey: String, symbolName: String, width: CGFloat, height: CGFloat) {
        let label = resourceKey.getLocalizedResource()
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: label)
        image?.isTemplate = true
        symbolConfiguration = .init(pointSize: 14, weight: .regular)
        imagePosition = .imageOnly
        bezelStyle = .accessoryBarAction
        isBordered = false
        focusRingType = .default
        contentTintColor = App.brush("App.Theme.IconBaseBrush")
        setAccessibilityLabel(label)
        toolTip = label
        isEnabled = false

        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}
