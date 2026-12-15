// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

extension Properties {
    @MainActor
    final class CustomizationPage: BasePropertiesPage {
        private var customizationViewModel: CustomizationViewModel?
        private let iconWell = NSImageView()

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            guard let customizationViewModel = CustomizationViewModel(appInstance, baseProperties) else { return }
            self.customizationViewModel = customizationViewModel

            let header = PropertiesStyles.sectionHeader("MacOS.ChooseCustomIcon".getLocalizedResource())
            let description = PropertiesStyles.propertyValue("MacOS.ChooseCustomIconDescription".getLocalizedResource())
            description.textColor = .secondaryLabelColor
            // Prose wraps at words; propertyValue wraps at characters for paths.
            description.lineBreakMode = .byWordWrapping

            // macOS: an editable image well takes a dropped image, as Finder's Get Info icon does.
            iconWell.isEditable = true
            iconWell.imageFrameStyle = .grayBezel
            iconWell.target = self
            iconWell.action = #selector(iconDropped)
            iconWell.setAccessibilityLabel("Customization".getLocalizedResource())
            NSLayoutConstraint.activate([iconWell.widthAnchor.constraint(equalToConstant: 96), iconWell.heightAnchor.constraint(equalToConstant: 96)])

            let pickedFilePathTextBox = NSTextField()
            pickedFilePathTextBox.isEditable = false
            pickedFilePathTextBox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            pickedFilePathTextBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
            let browse = NSButton(title: "Browse".getLocalizedResource(), target: self, action: #selector(openFilePicker))
            let pathRow = NSStackView(views: [pickedFilePathTextBox, browse])
            let restoreDefault = NSButton(title: "RestoreDefault".getLocalizedResource(), target: self, action: #selector(restoreDefaultIcon))
            let controls = NSStackView(views: [pathRow, restoreDefault])
            controls.orientation = .vertical
            controls.alignment = .leading
            pathRow.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
            let row = NSStackView(views: [iconWell, controls])
            row.alignment = .top
            row.spacing = 16

            fill(with: PropertiesStyles.tab([header, description, row]))

            PropertiesStyles.observe(self) { [weak self] in
                self?.iconWell.image = customizationViewModel.selectedIcon ?? customizationViewModel.defaultIcon
                pickedFilePathTextBox.stringValue = customizationViewModel.iconResourceItemPath ?? ""
            }
        }

        @objc private func iconDropped() {
            customizationViewModel?.selectedIcon = iconWell.image
        }

        @objc private func openFilePicker() {
            guard let window else { return }
            customizationViewModel?.openFilePicker(window)
        }

        @objc private func restoreDefaultIcon() {
            customizationViewModel?.restoreDefaultIcon()
        }

        override func saveChangesAsync() async -> Bool {
            await customizationViewModel?.updateIcon() ?? true
        }
    }
}
