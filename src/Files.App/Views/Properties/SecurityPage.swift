// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

extension Properties {
    @MainActor
    final class SecurityPage: BasePropertiesPage {
        private var securityViewModel: SecurityViewModel?
        // macOS: the POSIX access choices of Finder's Sharing & Permissions, as r, w and x bits; x is kept as it was.
        private static let posixChoices: [(key: String, bits: mode_t)] = [
            ("MacOS.ReadWrite", 6), ("MacOS.ReadOnly", 4), ("MacOS.WriteOnly", 2), ("MacOS.NoAccess", 0)
        ]

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            guard let securityViewModel = SecurityViewModel(parameter) else { return }
            self.securityViewModel = securityViewModel

            let errorText = PropertiesStyles.propertyValue()
            errorText.alignment = .center
            let unableToChange = Self.infoBar("exclamationmark.triangle.fill", .systemYellow,
                                              "SecurityRequireChangePermissions".getLocalizedResource())
            let permissionChange = Self.infoBar("xmark.octagon.fill", .systemRed, "")

            let entries = AccessControlEntriesTable([.init(title: "", width: 400) { entry in
                (entry.principal.fullNameHumanized ?? entry.principal.sid ?? "SecurityUnknownAccount".getLocalizedResource(),
                 entry.principal.glyph)
            }])
            entries.selectionChanged = { entry in
                if entry !== securityViewModel.selectedAccessControlEntry { securityViewModel.selectedAccessControlEntry = entry }
            }
            let add = NSButton(title: "Add".getLocalizedResource(), target: self, action: #selector(addAccessControlEntry))
            let remove = NSButton(title: "Remove".getLocalizedResource(), target: self, action: #selector(removeAccessControlEntry))
            let buttons = NSStackView(views: [NSView(), add, remove])

            let permissionsHeader = PropertiesStyles.sectionHeader("")
            let posixAccess = NSPopUpButton()
            posixAccess.addItems(withTitles: Self.posixChoices.map { $0.key.getLocalizedResource() })
            posixAccess.target = self
            posixAccess.action = #selector(changePosixAccess)
            posixAccess.setAccessibilityLabel("Access".getLocalizedResource())
            let posixRow = NSStackView(views: [PropertiesStyles.propertyName("Access"), posixAccess])
            let permissions = NSGridView()
            permissions.rowSpacing = 6
            permissions.columnSpacing = 12

            let advancedPermissions = SettingsCard(header: "AdvancedPermissions".getLocalizedResource(),
                                                   icon: SettingsIcon.symbol("lock.shield"))
            advancedPermissions.onClick = { [weak self] in
                guard let self else { return }
                navigate?(SecurityAdvancedPage(self.parameter))
            }

            let elements = NSStackView(views: [PropertiesStyles.propertyName("SecurityUsersGroupLabel.Text"), entries, buttons,
                                               permissionsHeader, posixRow, permissions])
            elements.orientation = .vertical
            elements.alignment = .leading
            for view in [entries, buttons] { view.widthAnchor.constraint(equalTo: elements.widthAnchor).isActive = true }
            fill(with: PropertiesStyles.tab([errorText, unableToChange, permissionChange, elements, advancedPermissions]))

            PropertiesStyles.observe(self) {
                let vm = securityViewModel
                errorText.stringValue = vm.errorMessage
                errorText.isHidden = vm.displayElements
                elements.isHidden = !vm.displayElements
                unableToChange.isHidden = !vm.isUnableToChangePermissionsInfoBarOpen
                (permissionChange.arrangedSubviews[1] as? NSTextField)?.stringValue = vm.permissionChangeInfoBarMessage
                permissionChange.isHidden = !vm.isPermissionChangeInfoBarOpen
                add.isEnabled = vm.isAddAccessControlEntryButtonEnabled
                remove.isEnabled = vm.isDeleteAccessControlEntryButtonEnabled
                entries.reload(vm.accessControlList.accessControlEntries, selected: vm.selectedAccessControlEntry)
                permissionsHeader.stringValue = vm.selectedItemHeaderText

                let selected = vm.selectedAccessControlEntry
                posixRow.isHidden = selected?.posixClass == nil
                posixAccess.isEnabled = vm.currentInstanceCanChangePermissions
                if let selected {
                    let rw = (selected.accessMaskFlags.contains(.read) ? 4 : 0) | (selected.accessMaskFlags.contains(.write) ? 2 : 0)
                    posixAccess.selectItem(at: Self.posixChoices.firstIndex { $0.bits == rw } ?? 3)
                }
                Self.fill(permissions, selected)
            }
        }

        private static func fill(_ grid: NSGridView, _ entry: AccessControlEntry?) {
            while grid.numberOfRows > 0 { grid.removeRow(at: 0) }
            guard let entry else { return }
            grid.addRow(with: [NSView(), PropertiesStyles.propertyName("Allow"), PropertiesStyles.propertyName("Deny")])
            for item in entry.accessMaskItems {
                let granted = item.accessMask == .null ? entry.specialAccess : item.isEnabled
                func mark(_ type: AccessControlEntryType) -> NSView {
                    guard granted, entry.accessControlType == type else { return NSView() }
                    let image = NSImageView(image: NSImage(systemSymbolName: "checkmark", accessibilityDescription: item.accessMaskName)!)
                    image.contentTintColor = .secondaryLabelColor
                    return image
                }
                grid.addRow(with: [NSTextField(labelWithString: item.accessMaskName), mark(.allow), mark(.deny)])
            }
            grid.column(at: 0).width = PropertiesStyles.propertyNameWidth + 40
            grid.column(at: 1).xPlacement = .center
            grid.column(at: 2).xPlacement = .center
        }

        static func infoBar(_ symbol: String, _ color: NSColor, _ message: String) -> NSStackView {
            let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
            icon.contentTintColor = color
            let text = PropertiesStyles.propertyValue(message)
            let bar = NSStackView(views: [icon, text])
            bar.alignment = .firstBaseline
            return bar
        }

        @objc private func addAccessControlEntry() {
            Task { await securityViewModel?.addAccessControlEntry() }
        }

        @objc private func removeAccessControlEntry() {
            securityViewModel?.removeAccessControlEntry()
        }

        @objc private func changePosixAccess(_ sender: NSPopUpButton) {
            guard let vm = securityViewModel, let entry = vm.selectedAccessControlEntry else { return }
            let execute: mode_t = entry.accessMaskFlags.contains(.executeFile) ? 1 : 0
            vm.setPosixPermissions(entry, Self.posixChoices[sender.indexOfSelectedItem].bits | execute)
        }
    }
}
