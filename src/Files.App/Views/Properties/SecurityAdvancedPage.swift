// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: the inheritance options (enable, convert, remove, reset child permissions) are commented out upstream and
// are not ported.
extension Properties {
    @MainActor
    final class SecurityAdvancedPage: BasePropertiesPage {
        private var securityAdvancedViewModel: SecurityAdvancedViewModel?

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            guard let vm = SecurityAdvancedViewModel(parameter) else { return }
            securityAdvancedViewModel = vm

            let owner = PropertiesStyles.propertyValue()
            let changingOwner = NSProgressIndicator()
            changingOwner.style = .spinning
            changingOwner.controlSize = .small
            changingOwner.startAnimation(nil)
            let change = NSButton(title: "Change".getLocalizedResource(), target: self, action: #selector(changeOwner))
            let group = PropertiesStyles.propertyValue()
            let ownerGrid = PropertiesStyles.grid([
                [PropertiesStyles.propertyName("SecurityOwnerLabel.Text"), NSStackView(views: [owner, changingOwner, change])],
                [PropertiesStyles.propertyName("MacOS.SecurityGroupLabel"), group]
            ])

            let errorText = PropertiesStyles.propertyValue()
            let unableToChange = SecurityPage.infoBar("exclamationmark.triangle.fill", .systemYellow,
                                                      "SecurityRequireChangePermissions".getLocalizedResource())
            let permissionChange = SecurityPage.infoBar("xmark.octagon.fill", .systemRed, "")

            let entries = AccessControlEntriesTable([
                .init(title: "Type".getLocalizedResource(), width: 70) { ($0.accessControlTypeHumanized, $0.accessControlTypeGlyph) },
                .init(title: "Principal".getLocalizedResource(), width: 180) {
                    ($0.principal.displayName ?? "SecurityUnknownAccount".getLocalizedResource(), $0.principal.glyph)
                },
                .init(title: "Access".getLocalizedResource(), width: 150) { ($0.accessMaskFlagsHumanized, nil) },
                .init(title: "Inherited".getLocalizedResource(), width: 60) { ($0.isInheritedHumanized, nil) },
                .init(title: "SecurityAdvancedAppliesTo".getLocalizedResource(), width: 160) { ($0.inheritanceFlagsHumanized, nil) }
            ])
            entries.selectionChanged = { entry in
                if entry !== vm.selectedAccessControlEntry { vm.selectedAccessControlEntry = entry }
            }
            let add = NSButton(title: "Add".getLocalizedResource(), target: self, action: #selector(addAccessControlEntry))
            let remove = NSButton(title: "Remove".getLocalizedResource(), target: self, action: #selector(removeAccessControlEntry))
            let buttons = NSStackView(views: [NSView(), add, remove])

            let permissionsHeader = PropertiesStyles.sectionHeader("")
            let permissions = NSStackView()
            permissions.orientation = .vertical
            permissions.alignment = .leading

            let elements = NSStackView(views: [entries, buttons, permissionsHeader, permissions])
            elements.orientation = .vertical
            elements.alignment = .leading
            for view in [entries, buttons] { view.widthAnchor.constraint(equalTo: elements.widthAnchor).isActive = true }
            fill(with: PropertiesStyles.tab([ownerGrid, errorText, unableToChange, permissionChange, elements]))

            PropertiesStyles.observe(self) {
                let acl = vm.accessControlList
                owner.stringValue = acl.owner.isValid ? acl.owner.fullNameHumanized ?? "" : "UnableToDisplayOwner".getLocalizedResource()
                owner.isHidden = vm.isChangingOwner
                changingOwner.isHidden = !vm.isChangingOwner
                group.stringValue = acl.group.fullNameHumanized ?? ""
                errorText.stringValue = vm.errorMessage
                errorText.isHidden = vm.displayElements
                elements.isHidden = !vm.displayElements
                unableToChange.isHidden = !vm.isUnableToChangePermissionsInfoBarOpen
                (permissionChange.arrangedSubviews[1] as? NSTextField)?.stringValue = vm.permissionChangeInfoBarMessage
                permissionChange.isHidden = !vm.isPermissionChangeInfoBarOpen
                add.isEnabled = vm.isAddAccessControlEntryButtonEnabled
                remove.isEnabled = vm.isDeleteAccessControlEntryButtonEnabled
                entries.reload(acl.accessControlEntries, selected: vm.selectedAccessControlEntry)
                permissionsHeader.stringValue = vm.selectedItemHeaderText

                permissions.arrangedSubviews.forEach { $0.removeFromSuperview() }
                guard let selected = vm.selectedAccessControlEntry else { return }
                for item in SecurityAdvancedAccessControlItemFactory.initialize(selected, true, selected.isFolder) {
                    let checkBox = NSButton(checkboxWithTitle: item.accessMaskName, target: nil, action: nil)
                    checkBox.state = item.isEnabled ? .on : .off
                    checkBox.isEnabled = false
                    permissions.addArrangedSubview(checkBox)
                }
            }
        }

        @objc private func changeOwner() {
            Task { await securityAdvancedViewModel?.changeOwner() }
        }

        @objc private func addAccessControlEntry() {
            Task { await securityAdvancedViewModel?.addAccessControlEntry() }
        }

        @objc private func removeAccessControlEntry() {
            securityAdvancedViewModel?.removeAccessControlEntry()
        }
    }
}
