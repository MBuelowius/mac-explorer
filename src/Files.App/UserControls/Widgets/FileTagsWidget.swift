// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class FileTagsWidget: NSView {
    private let viewModel: FileTagsWidgetViewModel
    private let grid = WidgetContainerItem.Grid(width: 220, height: 260, fill: true, maximumColumns: 6)
    private var subscription: AnyCancellable?

    init(_ viewModel: FileTagsWidgetViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        fill(with: grid)
        subscription = viewModel.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func reload() {
        let containers = viewModel.containers
        grid.update(count: containers.count) { [weak viewModel] index in
            TagCard(containers[index], viewModel: viewModel)
        }
    }

    private final class TagCard: NSView {
        init(_ container: WidgetFileTagsContainerItem, viewModel: FileTagsWidgetViewModel?) {
            super.init(frame: .zero)
            let title = WidgetContainerItem.Button(label: container.name)
            title.toolTip = "ViewMore".getLocalizedResource()
            title.invoke = { [weak viewModel] in viewModel?.navigateToPath("tag:\(container.uid)", isFolder: true) }
            let icon = ThemedIcon(style: "App.ThemedIcons.Tag")
            icon.isFilled = true
            icon.iconColorType = .custom
            icon.color = container.color
            let name = NSTextField(labelWithString: container.name)
            // macOS: 13 pt, the AppKit text size, instead of WinUI's 14.
            name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            name.lineBreakMode = .byTruncatingTail
            name.setAccessibilityElement(false)
            let header = NSStackView(views: [icon, name])
            header.spacing = 8
            title.fill(with: header, insets: .init(top: 0, left: 8, bottom: 0, right: 8))

            let options = WidgetContainerItem.Button.icon("ellipsis", label: "MoreOptions".getLocalizedResource())
            options.isHidden = container.tags.isEmpty
            options.invoke = { [weak options, weak viewModel] in
                guard let options, let viewModel else { return }
                let menu = NSMenu()
                viewModel.addMenuItem("OpenAllTaggedItems", to: menu) { [weak viewModel] in viewModel?.openAll(container) }
                options.showMenu(menu)
            }
            let divider = NSBox()
            divider.boxType = .separator

            // macOS: WinUI AdaptiveGridView in each tag card -> an AppKit grid inside a scroll view with no visible scrollbar.
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = false
            let document = DocumentView()
            document.translatesAutoresizingMaskIntoConstraints = false
            scroll.documentView = document
            let tags = WidgetContainerItem.Grid(width: 180, height: 32, fill: true)
            document.fill(with: tags, insets: .init(top: 4, left: 4, bottom: 4, right: 4))
            tags.update(count: container.tags.count) { [weak viewModel] index in
                let item = container.tags[index]
                let text = item.name ?? item.path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                let row = WidgetContainerItem.Button(label: text)
                row.toolTip = item.path
                row.invoke = { [weak viewModel] in
                    if let path = item.path { viewModel?.navigateToPath(path, isFolder: item.isFolder) }
                }
                row.itemMenu = { [weak viewModel] in
                    viewModel?.buildItemContextMenu(item, isFolder: item.isFolder, allowsTerminal: true,
                                                    allowsCopy: false, allowsFileProperties: false)
                }
                let iconView = WidgetContainerItem.imageView(item.icon, size: 16)
                let label = NSTextField(labelWithString: text)
                label.lineBreakMode = .byTruncatingTail
                label.setAccessibilityElement(false)
                let content = NSStackView(views: [iconView, label])
                content.spacing = 8
                row.fill(with: content, insets: .init(top: 0, left: 8, bottom: 0, right: 8))
                return row
            }

            for view in [title, options, divider, scroll] as [NSView] {
                addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                title.topAnchor.constraint(equalTo: topAnchor, constant: 4),
                title.heightAnchor.constraint(equalToConstant: 28),
                title.trailingAnchor.constraint(lessThanOrEqualTo: options.leadingAnchor, constant: -4),
                options.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                options.centerYAnchor.constraint(equalTo: title.centerYAnchor),
                options.widthAnchor.constraint(equalToConstant: 28),
                options.heightAnchor.constraint(equalToConstant: 28),
                divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
                divider.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
                divider.heightAnchor.constraint(equalToConstant: 1),
                scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
                scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
                scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
                scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
                document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func draw(_ dirtyRect: NSRect) { WidgetContainerItem.drawCard(in: bounds) }

        private final class DocumentView: NSView {
            override var isFlipped: Bool { true }
        }
    }
}
