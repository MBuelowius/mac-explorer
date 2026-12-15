// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls
import Testing

@Test func upstreamThemedIconStylesResolveAndParse() throws {
    let keys = [
        "Actions.Copying", "Actions.Moving",
        "NavForward", "NavUp",
        "Favorite", "FavoriteAdd",
        "Git.Pull", "Git.Push",
        "Grouping", "Sorting",
        "New.Item", "New.File",
        "Open", "OpenInTerminal",
        "PanelLeft", "PanelLeftClose",
        "Properties.General", "Properties.Security",
        "Settings.General", "Settings.Appearance",
        "Settings.General.Toolbar", "Settings.General.Statusbar",
        "IconLayout.Grid", "IconSize.Compact",
        "IconLayout.Grid.28", "IconLayout.List.28",
        "Status.Added", "Status.Removed",
        "Panes.Vertical", "Panes.Single"
    ]

    for key in keys {
        let style = try #require(ThemedIconStyle.named("App.ThemedIcons.\(key)"))
        #expect(!style.layers.isEmpty, Comment(rawValue: key))
    }

    #expect(ThemedIconStyle.styles.count == 225)
    for (key, style) in ThemedIconStyle.styles {
        let paths = [style.outlineIconData, style.filledIconData] + style.layers.map(\.pathData)
        let populatedPaths = paths.filter { !$0.isEmpty }
        #expect(!populatedPaths.isEmpty, Comment(rawValue: key))
        for (index, path) in populatedPaths.enumerated() {
            let geometry = XAMLPathGeometry(path)
            #expect(geometry?.path.isEmpty == false, Comment(rawValue: "\(key) path \(index)"))
        }
    }
}

// A misspelt symbol would only show up as a blank toolbar button.
@Test @MainActor func toolbarSystemSymbolsExistAndReplaceKnownThemedIcons() {
    for (key, symbol) in ToolbarButton.systemSymbolNames {
        // One-scalar keys are Segoe Fluent Icons code points, which have no ThemedIcon style.
        if key.unicodeScalars.count > 1 { #expect(ThemedIconStyle.named(key) != nil, Comment(rawValue: key)) }
        #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, Comment(rawValue: symbol))
        #expect(ToolbarButton.menuImage(forThemedIcon: key, appearance: NSAppearance(named: .aqua)!)?.isTemplate == true)
    }
    #expect(ToolbarButton.systemSymbolName(forThemedIcon: "App.ThemedIcons.Cut") == "scissors")
}
