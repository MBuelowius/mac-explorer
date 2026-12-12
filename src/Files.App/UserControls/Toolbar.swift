// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class Toolbar: NSView {
    init() {
        super.init(frame: .zero)

        // macOS: WinUI CommandBar's card and icon glyphs -> a Liquid Glass surface and AppKit SF Symbol buttons.
        let rootGrid = NSGlassEffectView()
        rootGrid.cornerRadius = 8
        rootGrid.tintColor = App.brush("App.Theme.Toolbar.BackgroundBrush")
        let commandBars = NSView()
        rootGrid.contentView = commandBars
        fill(with: rootGrid)

        let contextCommandBar = makeContextCommandBar()
        let baseCommandBar = makeBaseCommandBar()
        commandBars.addSubview(contextCommandBar)
        commandBars.addSubview(baseCommandBar)
        contextCommandBar.translatesAutoresizingMaskIntoConstraints = false
        baseCommandBar.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),
            contextCommandBar.leadingAnchor.constraint(equalTo: commandBars.leadingAnchor, constant: 4),
            contextCommandBar.trailingAnchor.constraint(equalTo: baseCommandBar.leadingAnchor),
            contextCommandBar.centerYAnchor.constraint(equalTo: commandBars.centerYAnchor),
            baseCommandBar.centerYAnchor.constraint(equalTo: commandBars.centerYAnchor),
            baseCommandBar.trailingAnchor.constraint(equalTo: commandBars.trailingAnchor, constant: -4)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    private func makeContextCommandBar() -> NSStackView {
        let newItem = ShellButton(resourceKey: "Create", symbolName: "plus", width: 32, height: 32)
        let divider = ShellSurface(fillColor: App.brush("DividerStrokeColorDefaultBrush"))
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 16).isActive = true

        let group: [(String, String)] = [
            ("Cut", "scissors"),
            ("Copy", "document.on.document"),
            ("Paste", "clipboard"),
            ("Rename", "pencil"),
            ("Share", "square.and.arrow.up"),
            ("Delete", "trash"),
            ("Properties", "info.circle")
        ]

        let actions = group.map { key, symbol in
            ShellButton(resourceKey: key, symbolName: symbol, width: 32, height: 32)
        }
        let contextCommandBar = NSStackView(views: [newItem, divider] + actions)
        contextCommandBar.alignment = .centerY
        contextCommandBar.spacing = 2
        for action in actions {
            contextCommandBar.setVisibilityPriority(.detachOnlyIfNecessary, for: action)
        }
        contextCommandBar.setVisibilityPriority(.detachOnlyIfNecessary, for: divider)
        return contextCommandBar
    }

    private func makeBaseCommandBar() -> NSStackView {
        let filterHeader = ShellButton(
            resourceKey: "ToggleFilterHeader", symbolName: "line.3.horizontal.decrease", width: 40, height: 32
        )
        let selectionOptions = ShellButton(
            resourceKey: "SelectionOptions", symbolName: "checkmark.square", width: 46, height: 32
        )
        let arrangementOptions = ShellButton(
            resourceKey: "Sort", symbolName: "arrow.up.arrow.down", width: 46, height: 32
        )
        let layoutOptionsButton = ShellButton(
            resourceKey: "Layout", symbolName: "square.grid.2x2", width: 46, height: 32
        )
        let previewPane = ShellButton(
            resourceKey: "TogglePreviewPane", symbolName: "sidebar.right", width: 40, height: 32
        )

        let baseCommandBar = NSStackView(views: [
            filterHeader, selectionOptions, arrangementOptions, layoutOptionsButton, previewPane
        ])
        baseCommandBar.alignment = .centerY
        baseCommandBar.spacing = 0
        return baseCommandBar
    }
}
