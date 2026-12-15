// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class DrivesWidget: NSView {
    private let viewModel: DrivesWidgetViewModel
    private let grid = WidgetContainerItem.Grid(width: 240, height: 72, fill: false)
    private var subscription: AnyCancellable?

    init(_ viewModel: DrivesWidgetViewModel) {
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
            return Self.card(item, viewModel: viewModel, menu: { [weak viewModel] in viewModel?.itemMenu(item) },
                             storageAction: item.showStorageSettings ? { [weak viewModel] in viewModel?.openStorageSettings() } : nil)
        }
    }

    static func card(_ item: WidgetDriveCardItem, viewModel: BaseWidgetViewModel?,
                     menu: @escaping () -> NSMenu?, storageAction: (() -> Void)? = nil) -> NSView {
        let drive = item.drive
        let card = WidgetContainerItem.Button(label: drive.text)
        card.toolTip = drive.text
        card.invoke = { [weak viewModel] in viewModel?.navigateToPath(drive.id, isFolder: true) }
        card.openInNewTab = { [weak viewModel] in viewModel?.navigateToPath(drive.id, isFolder: true, inNewTab: true) }
        card.itemMenu = menu

        let image = WidgetContainerItem.imageView(item.thumbnail, size: 32)
        let title = NSTextField(labelWithString: drive.text)
        // macOS: 13 and 11 pt, the AppKit text sizes, instead of WinUI's 14 and 12.
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.setAccessibilityElement(false)
        card.addSubview(image)
        card.addSubview(title)
        title.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            image.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            title.centerYAnchor.constraint(equalTo: card.topAnchor, constant: 17)
        ])

        if let space = drive.spaceText {
            // macOS: WinUI ProgressBar -> a determinate NSProgressIndicator, which draws usage in the system accent
            // colour on the system track as upstream's bar does in its theme brushes.
            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.isIndeterminate = false
            bar.controlSize = .small
            bar.minValue = 0
            bar.maxValue = Double(drive.maxSpace)
            bar.doubleValue = Double(drive.spaceUsed)
            bar.setAccessibilityLabel(drive.text)
            let details = NSTextField(labelWithString: space)
            details.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            details.textColor = .secondaryLabelColor
            details.lineBreakMode = .byTruncatingTail
            details.toolTip = space
            card.setAccessibilityHelp(space)
            card.addSubview(bar)
            card.addSubview(details)
            bar.translatesAutoresizingMaskIntoConstraints = false
            details.translatesAutoresizingMaskIntoConstraints = false
            let trailing = bar.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: storageAction == nil ? -8 : -36)
            NSLayoutConstraint.activate([
                bar.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                trailing,
                bar.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                details.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                details.trailingAnchor.constraint(equalTo: title.trailingAnchor),
                details.centerYAnchor.constraint(equalTo: card.bottomAnchor, constant: -17)
            ])
        }

        if let storageAction {
            let storage = WidgetContainerItem.Button.icon("gearshape", label: "MacOS.OpenStorageSettings".getLocalizedResource())
            storage.invoke = storageAction
            card.addSubview(storage)
            storage.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                storage.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
                storage.centerYAnchor.constraint(equalTo: card.centerYAnchor),
                storage.widthAnchor.constraint(equalToConstant: 24),
                storage.heightAnchor.constraint(equalToConstant: 24)
            ])
        }
        return card
    }
}
