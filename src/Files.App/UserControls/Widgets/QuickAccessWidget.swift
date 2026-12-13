// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class QuickAccessWidget: NSView {
    private let viewModel: QuickAccessWidgetViewModel
    private let grid = WidgetContainerItem.Grid(width: 100, height: 72, fill: true, maximumColumns: 6)
    private var subscription: AnyCancellable?

    init(_ viewModel: QuickAccessWidgetViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        fill(with: grid)
        subscription = viewModel.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func reload() {
        let items = viewModel.items
        grid.update(count: items.count) { [weak viewModel] index in
            let item = items[index]
            let card = WidgetContainerItem.Button(label: item.text, isCard: true)
            card.toolTip = item.path
            card.invoke = {
                if let path = item.path { viewModel?.navigateToPath(path, isFolder: true) }
            }
            card.openInNewTab = {
                if let path = item.path { viewModel?.navigateToPath(path, isFolder: true, inNewTab: true) }
            }
            card.itemMenu = { viewModel?.buildItemContextMenu(item, isFolder: true, allowsTerminal: true) }

            let image = WidgetContainerItem.imageView(item.thumbnail, size: 32)
            let title = NSTextField(labelWithString: item.text)
            title.font = .systemFont(ofSize: 14)
            title.alignment = .center
            title.lineBreakMode = .byTruncatingTail
            title.translatesAutoresizingMaskIntoConstraints = false
            title.setAccessibilityElement(false)
            card.addSubview(image)
            card.addSubview(title)
            NSLayoutConstraint.activate([
                image.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                image.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
                title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
                title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
                title.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8)
            ])
            if item.isPinned {
                let pin = ThemedIcon(style: "App.ThemedIcons.Actions.Pinned.12")
                card.addSubview(pin)
                pin.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    pin.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
                    pin.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8)
                ])
            }
            return card
        }
    }
}
