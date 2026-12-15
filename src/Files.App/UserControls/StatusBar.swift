// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class StatusBar: NSView {
    private let directoryItemCount = NSTextField(labelWithString: "")
    private let selectedItemsCountString = NSTextField(labelWithString: "")
    private let itemSize = NSTextField(labelWithString: "")
    private let selectedItemsCountDivider = NSBox()
    private let itemSizeDivider = NSBox()

    init() {
        super.init(frame: .zero)

        let infoTextPanel = NSStackView(views: [
            directoryItemCount,
            selectedItemsCountDivider,
            selectedItemsCountString,
            itemSizeDivider,
            itemSize
        ])
        infoTextPanel.alignment = .centerY
        infoTextPanel.spacing = 8
        infoTextPanel.detachesHiddenViews = true
        // macOS: WinUI's 14 pt status text -> Finder's 11 pt secondary status bar text.
        for field in [directoryItemCount, selectedItemsCountString, itemSize] {
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingTail
        }
        // macOS: WinUI Rectangle separators -> AppKit hairline boxes.
        for divider in [selectedItemsCountDivider, itemSizeDivider] {
            divider.boxType = .custom
            divider.borderWidth = 0
            divider.fillColor = .separatorColor
            divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
            divider.heightAnchor.constraint(equalToConstant: 12).isActive = true
        }

        let topDivider = NSBox()
        topDivider.boxType = .custom
        topDivider.borderWidth = 0
        topDivider.fillColor = .separatorColor
        addSubview(topDivider)
        addSubview(infoTextPanel)
        topDivider.translatesAutoresizingMaskIntoConstraints = false
        infoTextPanel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            // macOS: Finder's 28 pt status bar in place of WinUI's 32 pt.
            heightAnchor.constraint(equalToConstant: 28),
            topDivider.topAnchor.constraint(equalTo: topAnchor),
            topDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),
            infoTextPanel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            infoTextPanel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            infoTextPanel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setInfoText(directoryItemCount: nil, selectedItemsCount: nil, itemSize: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func update(from page: any IShellPage, format: StatusBarItemCountFormat) {
        let model = StatusBarViewModel(page: page, format: format)
        setInfoText(directoryItemCount: model.directoryItemCount, selectedItemsCount: model.selectedItemsCount, itemSize: model.itemSize)
    }

    private func setInfoText(directoryItemCount: String?, selectedItemsCount: String?, itemSize: String?) {
        let fields = [self.directoryItemCount, selectedItemsCountString, self.itemSize]
        for (field, text) in zip(fields, [directoryItemCount, selectedItemsCount, itemSize]) {
            field.stringValue = text ?? ""
            field.isHidden = field.stringValue.isEmpty
        }
        selectedItemsCountDivider.isHidden = fields[0].isHidden || fields[1].isHidden
        itemSizeDivider.isHidden = fields[2].isHidden || (fields[0].isHidden && fields[1].isHidden)
    }
}
