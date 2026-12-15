// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

extension Properties {
    @MainActor
    final class HashesPage: BasePropertiesPage, NSTextFieldDelegate {
        private var hashesViewModel: HashesViewModel?
        private let hashInputTextBox = NSTextField()

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            guard let item = parameter.parameter as? ListedItem else { return }
            let hashesViewModel = HashesViewModel(item)
            self.hashesViewModel = hashesViewModel

            hashInputTextBox.placeholderString = "EnterHashToCompare".getLocalizedResource()
            hashInputTextBox.setAccessibilityLabel("EnterHashToCompare".getLocalizedResource())
            hashInputTextBox.delegate = self
            let compareFileButton = NSButton(title: "CompareFile".getLocalizedResource(), target: self, action: #selector(compareFile))
            let hashComparisonGrid = NSStackView(views: [hashInputTextBox, compareFileButton])
            hashComparisonGrid.spacing = 8

            let infoBarIcon = NSImageView()
            let infoBarMessage = NSTextField(labelWithString: "")
            let hashMatchInfoBar = NSStackView(views: [infoBarIcon, infoBarMessage])
            hashMatchInfoBar.spacing = 6

            let selectAlgorithmsButton = NSButton(image: NSImage(systemSymbolName: "eye", accessibilityDescription: nil)!,
                                                  target: self, action: #selector(showSelectAlgorithmsMenu))
            selectAlgorithmsButton.isBordered = false
            selectAlgorithmsButton.toolTip = "SelectHashesToShow".getLocalizedResource()
            selectAlgorithmsButton.setAccessibilityLabel("SelectHashesToShow".getLocalizedResource())
            var rows: [[NSView]] = [
                [PropertiesStyles.propertyName("Algorithm"), PropertiesStyles.propertyName("HashValue"), selectAlgorithmsButton],
                [PropertiesStyles.separator()]
            ]
            var updates: [() -> Void] = []
            for (index, hashInfoItem) in hashesViewModel.hashes.enumerated() {
                let calculatingText = NSTextField(labelWithString: "Calculating".getLocalizedResource())
                let calculatingBar = NSProgressIndicator()
                calculatingBar.isIndeterminate = true
                calculatingBar.style = .bar
                calculatingBar.controlSize = .small
                calculatingBar.widthAnchor.constraint(equalToConstant: 100).isActive = true
                calculatingBar.startAnimation(nil)
                let calculatingPanel = NSStackView(views: [calculatingText, calculatingBar])
                calculatingPanel.spacing = 16
                let hashValueText = NSTextField(labelWithString: "")
                hashValueText.isSelectable = true
                hashValueText.lineBreakMode = .byTruncatingTail
                hashValueText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                let value = NSStackView(views: [calculatingPanel, hashValueText])
                let copyHashButton = NSButton(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)!,
                                              target: self, action: #selector(copyHash))
                copyHashButton.isBordered = false
                copyHashButton.tag = index
                copyHashButton.toolTip = "Copy".getLocalizedResource()
                copyHashButton.setAccessibilityLabel("Copy".getLocalizedResource())
                let algorithm = NSTextField(labelWithString: hashInfoItem.algorithm)
                algorithm.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
                algorithm.textColor = .secondaryLabelColor
                rows.append([algorithm, value, copyHashButton])
                let row = rows.count - 1
                updates.append { [weak self] in
                    guard let grid = self?.hashesListGrid else { return }
                    grid.row(at: row).isHidden = !hashInfoItem.isEnabled
                    calculatingPanel.isHidden = !hashInfoItem.isCalculating
                    hashValueText.isHidden = hashInfoItem.isCalculating
                    hashValueText.stringValue = hashInfoItem.hashValue ?? ""
                    hashValueText.toolTip = hashInfoItem.hashValue
                    copyHashButton.isHidden = !hashInfoItem.isCalculated
                }
            }
            let hashesListGrid = PropertiesStyles.grid(rows)
            hashesListGrid.column(at: 0).width = 64
            hashesListGrid.rowAlignment = .none
            hashesListGrid.row(at: 1).mergeCells(in: NSRange(location: 0, length: 3))
            for row in 0..<hashesListGrid.numberOfRows { hashesListGrid.row(at: row).yPlacement = .center }
            self.hashesListGrid = hashesListGrid

            fill(with: PropertiesStyles.tab([hashComparisonGrid, hashMatchInfoBar, hashesListGrid]))

            PropertiesStyles.observe(self) { [weak self] in
                let input = hashesViewModel.hashInput ?? ""
                if self?.hashInputTextBox.stringValue != input { self?.hashInputTextBox.stringValue = input }
                hashMatchInfoBar.isHidden = !hashesViewModel.isInfoBarOpen
                let success = hashesViewModel.infoBarSeverity == .success
                infoBarIcon.image = NSImage(systemSymbolName: success ? "checkmark.circle.fill" : "xmark.octagon.fill",
                                            accessibilityDescription: nil)
                infoBarIcon.contentTintColor = success ? .systemGreen : .systemRed
                infoBarMessage.stringValue = hashesViewModel.infoBarTitle ?? ""
                updates.forEach { $0() }
            }
        }

        private var hashesListGrid: NSGridView?

        func controlTextDidChange(_ notification: Notification) {
            hashesViewModel?.hashInput = hashInputTextBox.stringValue
        }

        @objc private func compareFile() {
            guard let window else { return }
            hashesViewModel?.compareFile(window)
        }

        // macOS: a menu closes after each choice, unlike the flyout upstream keeps open.
        @objc private func showSelectAlgorithmsMenu(_ sender: NSButton) {
            guard let hashesViewModel else { return }
            let menu = NSMenu()
            for hashInfoItem in hashesViewModel.hashes {
                let item = NSMenuItem(title: hashInfoItem.algorithm, action: #selector(toggleAlgorithm), keyEquivalent: "")
                item.target = self
                item.state = hashInfoItem.isEnabled ? .on : .off
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
        }

        @objc private func toggleAlgorithm(_ sender: NSMenuItem) {
            hashesViewModel?.toggleIsEnabled(sender.title)
        }

        @objc private func copyHash(_ sender: NSButton) {
            guard let hashValue = hashesViewModel?.hashes[sender.tag].hashValue else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hashValue, forType: .string)
        }

        override func dispose() {
            super.dispose()
            hashesViewModel?.dispose()
        }
    }
}
