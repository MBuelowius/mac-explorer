// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class NetworkLocationsWidget: NSView {
    private let viewModel: NetworkLocationsWidgetViewModel
    private let grid = WidgetContainerItem.Grid(width: 240, height: 72, fill: false)
    private let info = NSBox()
    private var gridBottom: NSLayoutConstraint!
    private var infoBottom: NSLayoutConstraint!
    private var subscription: AnyCancellable?

    init(_ viewModel: NetworkLocationsWidgetViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        info.boxType = .custom
        // macOS: WinUI InfoBar card brushes -> a stroke-free system fill and the info.circle symbol.
        info.cornerRadius = 8
        info.borderColor = .clear
        info.fillColor = .quaternarySystemFill
        info.contentViewMargins = .zero

        let icon = NSImageView(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let message = NSTextField(wrappingLabelWithString: "NoNetworkLocationsInfo".getLocalizedResource())
        let disable = NSButton(title: "Disable".getLocalizedResource(), target: self, action: #selector(disableWidget))
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [icon, message, disable])
        row.alignment = .centerY
        row.spacing = 8
        info.contentView?.fill(with: row, insets: .init(top: 8, left: 12, bottom: 8, right: 8))
        for view in [grid, info] as [NSView] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor)
            ])
        }
        gridBottom = grid.bottomAnchor.constraint(equalTo: bottomAnchor)
        infoBottom = info.bottomAnchor.constraint(equalTo: bottomAnchor)

        subscription = viewModel.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    var optionsButton: WidgetContainerItem.Button {
        let button = WidgetContainerItem.Button.icon("ellipsis", label: "MoreOptions".getLocalizedResource())
        button.invoke = { [weak button, weak viewModel] in
            guard let button, let viewModel else { return }
            let menu = NSMenu()
            viewModel.addMenuItem("MacOS.ConnectToServer", asksForInput: true, to: menu) { [weak viewModel] in viewModel?.connectToServer() }
            button.showMenu(menu)
        }
        return button
    }

    private func reload() {
        let items = viewModel.items
        grid.update(count: items.count) { [weak viewModel] index in
            let item = items[index]
            return DrivesWidget.card(item, viewModel: viewModel, menu: { [weak viewModel] in viewModel?.itemMenu(item) })
        }
        grid.isHidden = items.isEmpty
        info.isHidden = !items.isEmpty
        if items.isEmpty {
            gridBottom.isActive = false
            infoBottom.isActive = true
        } else {
            infoBottom.isActive = false
            gridBottom.isActive = true
        }
    }

    @objc private func disableWidget() { viewModel.disableWidget() }
}
