// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class StatusBar: NSView {
    private let directoryItemCount = NSTextField(labelWithString: "")
    private let selectedItemsCountString = NSTextField(labelWithString: "")
    private let itemSize = NSTextField(labelWithString: "")
    private let selectedItemsCountDivider = ShellSurface(fillColor: App.brush("DividerStrokeColorDefaultBrush"))
    private let itemSizeDivider = ShellSurface(fillColor: App.brush("DividerStrokeColorDefaultBrush"))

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
        for field in [directoryItemCount, selectedItemsCountString, itemSize] {
            field.font = .systemFont(ofSize: 11)
            field.textColor = App.brush("TextFillColorSecondaryBrush")
            field.lineBreakMode = .byTruncatingTail
        }
        for divider in [selectedItemsCountDivider, itemSizeDivider] {
            divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
            divider.heightAnchor.constraint(equalToConstant: 12).isActive = true
        }

        let topDivider = ShellSurface(fillColor: App.brush("DividerStrokeColorDefaultBrush"))
        addSubview(topDivider)
        addSubview(infoTextPanel)
        topDivider.translatesAutoresizingMaskIntoConstraints = false
        infoTextPanel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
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

    func setInfoText(directoryItemCount: String?, selectedItemsCount: String?, itemSize: String?) {
        let fields = [self.directoryItemCount, selectedItemsCountString, self.itemSize]
        for (field, text) in zip(fields, [directoryItemCount, selectedItemsCount, itemSize]) {
            field.stringValue = text ?? ""
            field.isHidden = field.stringValue.isEmpty
        }
        selectedItemsCountDivider.isHidden = fields[0].isHidden || fields[1].isHidden
        itemSizeDivider.isHidden = fields[2].isHidden || (fields[0].isHidden && fields[1].isHidden)
    }
}
