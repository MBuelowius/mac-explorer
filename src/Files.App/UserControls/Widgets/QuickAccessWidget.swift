// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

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
            let card = WidgetContainerItem.Button(label: item.text)
            card.toolTip = item.path
            card.invoke = {
                if let path = item.path { viewModel?.navigateToPath(path, isFolder: true) }
            }
            card.openInNewTab = {
                if let path = item.path { viewModel?.navigateToPath(path, isFolder: true, inNewTab: true) }
            }
            card.itemMenu = { viewModel?.buildItemContextMenu(item, isFolder: true, allowsTerminal: true) }

            // macOS: Finder icon-view proportions, a 40 pt NSWorkspace folder icon over a 12 pt label, instead of
            // WinUI's 32 pt icon over 14 pt text on a card.
            let image = WidgetContainerItem.imageView(item.thumbnail, size: 40)
            let title = NSTextField(labelWithString: item.text)
            title.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            title.alignment = .center
            title.lineBreakMode = .byTruncatingTail
            title.translatesAutoresizingMaskIntoConstraints = false
            title.setAccessibilityElement(false)
            card.addSubview(image)
            card.addSubview(title)
            NSLayoutConstraint.activate([
                image.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                image.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
                title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
                title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
                title.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6)
            ])
            if item.isPinned {
                // macOS: the pin glyph -> an SF Symbol shown only on hover, as Finder reveals secondary item marks;
                // the pinned state stays in the item's accessibility help.
                let pin = NSImageView(image: NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil) ?? NSImage())
                pin.symbolConfiguration = .init(pointSize: 9, weight: .regular)
                pin.contentTintColor = .secondaryLabelColor
                pin.setAccessibilityElement(false)
                card.addSubview(pin)
                card.hoverOnlyView = pin
                card.setAccessibilityHelp("Pinned".getLocalizedResource())
                pin.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    pin.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
                    pin.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6)
                ])
            }
            return card
        }
    }
}
