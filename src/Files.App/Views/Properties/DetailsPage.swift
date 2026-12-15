// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

extension Properties {
    @MainActor
    final class DetailsPage: BasePropertiesPage, NSTextFieldDelegate {
        private let list = NSStackView()
        private var editedFields: [ObjectIdentifier: (section: Int, index: Int)] = [:]
        private var dateLabels: [(label: NSTextField, property: FileProperty)] = []
        private var updateDateDisplayTimer: Timer?

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            let vm = viewModel

            let loadingRing = NSProgressIndicator()
            loadingRing.style = .spinning
            loadingRing.controlSize = .small
            loadingRing.startAnimation(nil)
            let loadingText = NSTextField(labelWithString: "Loading".getLocalizedResource())
            loadingText.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            let loadingStatePanel = NSStackView(views: [loadingRing, loadingText])
            loadingStatePanel.orientation = .vertical
            loadingStatePanel.spacing = 8
            addSubview(loadingStatePanel)
            loadingStatePanel.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                loadingStatePanel.centerXAnchor.constraint(equalTo: centerXAnchor),
                loadingStatePanel.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])

            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 12
            let clearPropertiesButton = NSButton(title: "ClearPropertiesButton.Content".getLocalizedResource(),
                                                 target: self, action: #selector(clearProperties))
            let mainList = PropertiesStyles.tab([list, clearPropertiesButton])
            fill(with: mainList)

            PropertiesStyles.observe(self) { [weak self] in
                loadingStatePanel.isHidden = vm.isPropertiesLoaded
                mainList.isHidden = !vm.isPropertiesLoaded
                self?.reload(vm.propertySections)
            }
            updateDateDisplayTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.dateLabels.forEach { $0.label.stringValue = $0.property.valueText ?? "" }
                }
            }
        }

        // macOS: each section is a header and a grid instead of an expanded WinUI Expander, as in Finder's Get Info.
        private func reload(_ sections: [FilePropertySection]) {
            list.arrangedSubviews.forEach { $0.removeFromSuperview() }
            editedFields = [:]
            dateLabels = []
            for (sectionIndex, section) in sections.enumerated() {
                let rows: [[NSView]] = section.properties.enumerated().map { index, property in
                    let name = NSTextField(wrappingLabelWithString: property.name)
                    name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
                    name.textColor = .secondaryLabelColor
                    return [name, valueView(property, sectionIndex, index)]
                }
                let grid = PropertiesStyles.grid(rows)
                list.addArrangedSubview(PropertiesStyles.sectionHeader(section.title))
                list.addArrangedSubview(grid)
                grid.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        }

        private func valueView(_ property: FileProperty, _ section: Int, _ index: Int) -> NSView {
            guard !property.isReadOnly else {
                let label = PropertiesStyles.propertyValue(property.valueText ?? "")
                if property.value is Date { dateLabels.append((label, property)) }
                return label
            }
            let textBox = NSTextField(string: property.value as? String ?? "")
            textBox.placeholderString = property.name
            textBox.setAccessibilityLabel(property.name)
            textBox.delegate = self
            editedFields[ObjectIdentifier(textBox)] = (section, index)
            return textBox
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let textBox = notification.object as? NSTextField,
                  let (section, index) = editedFields[ObjectIdentifier(textBox)] else { return }
            let value = textBox.stringValue
            if (viewModel.propertySections[section].properties[index].value as? String ?? "") != value {
                viewModel.propertySections[section].properties[index].value = value
                viewModel.propertySections[section].properties[index].modified = true
            }
        }

        override func loadPropertiesAsync() async {
            async let base: Void = super.loadPropertiesAsync()
            if let fileProps = baseProperties as? IFileProperties {
                await fileProps.getSystemFilePropertiesAsync()
                viewModel.isPropertiesLoaded = true
            }
            await base
        }

        override func saveChangesAsync() async -> Bool {
            window?.makeFirstResponder(nil)
            while true {
                do {
                    if let fileProps = baseProperties as? IFileProperties {
                        try await fileProps.syncPropertyChangesAsync()
                    }
                    return true
                } catch {
                    guard let window else { return false }
                    let dialog = NSAlert()
                    dialog.messageText = "PropertySaveErrorDialogTitle".getLocalizedResource()
                    dialog.informativeText = "PropertySaveErrorMessageText".getLocalizedResource()
                    dialog.addButton(withTitle: "Retry".getLocalizedResource())
                    dialog.addButton(withTitle: "PropertySaveErrorDialog.SecondaryButtonText".getLocalizedResource())
                    dialog.addButton(withTitle: "Cancel".getLocalizedResource())
                    switch await dialog.beginSheetModal(for: window) {
                    case .alertFirstButtonReturn: continue
                    case .alertSecondButtonReturn: return true
                    default: return false
                    }
                }
            }
        }

        // macOS: the confirmation flyout becomes a sheet, which is how AppKit asks before a destructive action.
        @objc private func clearProperties() {
            guard let window, let fileProps = baseProperties as? IFileProperties else { return }
            let dialog = NSAlert()
            dialog.messageText = "ClearPropertiesFlyoutText.Text".getLocalizedResource()
            dialog.addButton(withTitle: "Clear".getLocalizedResource())
            dialog.addButton(withTitle: "Cancel".getLocalizedResource())
            Task {
                guard await dialog.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
                do { try await fileProps.clearPropertiesAsync() } catch { window.presentError(error) }
            }
        }

        override func dispose() {
            super.dispose()
            updateDateDisplayTimer?.invalidate()
        }
    }
}
