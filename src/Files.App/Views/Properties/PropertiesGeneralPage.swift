// Copyright (c) Files Community
// Licensed under the MIT License.
// macOS: SwiftPM needs unique file names in a target; the settings GeneralPage.swift already exists.

import AppKit
import FilesAppControls

extension Properties {
    @MainActor
    final class GeneralPage: BasePropertiesPage, NSTextFieldDelegate {
        private let itemFileName = NSTextField()
        private var updateDateDisplayTimer: Timer?

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            let vm = viewModel

            let icon = NSImageView()
            icon.imageScaling = .scaleProportionallyUpOrDown
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 48), icon.heightAnchor.constraint(equalToConstant: 48)])
            itemFileName.placeholderString = "PropertyItemName".getLocalizedResource()
            itemFileName.setAccessibilityLabel("PropertyItemName".getLocalizedResource())
            itemFileName.font = .systemFont(ofSize: NSFont.systemFontSize + 2)
            itemFileName.delegate = self
            let count = PropertiesStyles.propertyValue()
            count.textColor = .secondaryLabelColor
            let nameStack = NSStackView(views: [itemFileName, count])
            nameStack.orientation = .vertical
            nameStack.alignment = .leading
            let overview = NSStackView(views: [icon, nameStack])
            overview.alignment = .centerY
            overview.spacing = 12
            itemFileName.widthAnchor.constraint(equalTo: nameStack.widthAnchor).isActive = true

            let type = PropertiesStyles.propertyValue()
            let fileSystem = PropertiesStyles.propertyValue()
            let location = PropertiesStyles.propertyValue()
            let size = PropertiesStyles.propertyValue()
            let sizeOnDisk = PropertiesStyles.propertyValue()
            let uncompressedSize = PropertiesStyles.propertyValue()
            let created = PropertiesStyles.propertyValue()
            let modified = PropertiesStyles.propertyValue()
            let accessed = PropertiesStyles.propertyValue()
            let sizeProgress = Self.progress()
            let sizeOnDiskProgress = Self.progress()
            let opensWith = PropertiesStyles.propertyValue()
            let changeOpensWith = NSButton(title: "Change".getLocalizedResource(), target: self, action: #selector(changeOpensWith))

            let details = PropertiesStyles.grid([
                [PropertiesStyles.propertyName("ItemType"), type],
                [PropertiesStyles.propertyName("PropertiesDriveFileSystem.Text"), fileSystem],
                [PropertiesStyles.propertyName("Location"), location],
                [PropertiesStyles.propertyName("SizeLabel"), Self.row(size, sizeProgress)],
                [PropertiesStyles.propertyName("SizeOnDiskLabel"), Self.row(sizeOnDisk, sizeOnDiskProgress)],
                [PropertiesStyles.propertyName("UncompressedSize"), uncompressedSize],
                [PropertiesStyles.separator()],
                [PropertiesStyles.propertyName("PropertiesCreated.Text"), created],
                [PropertiesStyles.propertyName("PropertiesModified.Text"), modified],
                [PropertiesStyles.propertyName("Accessed"), accessed],
                [PropertiesStyles.separator()],
                [PropertiesStyles.propertyName("OpenWith"), Self.row(opensWith, changeOpensWith)]
            ])
            for index in [6, 10] { details.row(at: index).mergeCells(in: NSRange(location: 0, length: 2)) }

            let drive = makeDriveDetails()

            let cleanup = SettingsCard(header: "CleanupDrive".getLocalizedResource(), icon: SettingsIcon.symbol("externaldrive.badge.checkmark"))
            cleanup.actionIconName = "arrow.up.forward"
            cleanup.onClick = {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
            }
            let format = SettingsCard(header: "FormatDrive".getLocalizedResource(), icon: SettingsIcon.symbol("externaldrive.badge.xmark"))
            format.actionIconName = "arrow.up.forward"
            format.onClick = {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app"))
            }

            let unblock = Self.checkBox("UnblockDownloadedFile")
            onToggle(unblock) { vm.isUnblockFileSelected = $0 ?? false }
            let security = SettingsExpander(header: "Security".getLocalizedResource(), icon: SettingsIcon.symbol("lock.shield"),
                                            items: [SettingsCard(header: "UnblockDownloadedFile".getLocalizedResource(), content: unblock)],
                                            isExpanded: true)

            let readOnly = Self.checkBox("ReadOnly")
            onToggle(readOnly) { vm.isReadOnlyEditedValue = $0 }
            let hidden = Self.checkBox("Hidden")
            onToggle(hidden) { vm.isHiddenEditedValue = $0 }
            let locked = Self.checkBox("MacOS.Locked")
            onToggle(locked) { vm.isLockedEditedValue = $0 }
            let compressed = Self.checkBox("CompressContents")
            compressed.isEnabled = false
            let readOnlyCard = SettingsCard(header: "ReadOnly".getLocalizedResource(), content: readOnly)
            let compressedCard = SettingsCard(header: "CompressContents".getLocalizedResource(), content: compressed)
            let attributes = SettingsExpander(
                header: "Attributes".getLocalizedResource(), icon: SettingsIcon.symbol("checklist"),
                items: [readOnlyCard, SettingsCard(header: "Hidden".getLocalizedResource(), content: hidden),
                        SettingsCard(header: "MacOS.Locked".getLocalizedResource(), content: locked), compressedCard],
                isExpanded: true)

            // Read-only is a file attribute, as upstream sets it only on files.
            let isReadOnlyApplicable = baseProperties is FileProperties
                || (baseProperties as? CombinedProperties)?.list.allSatisfy { !$0.isFolder } == true
            let page = PropertiesStyles.tab([overview, PropertiesStyles.separator(), details, drive, cleanup, format, security, attributes])
            fill(with: page)

            PropertiesStyles.observe(self) { [weak self] in
                guard let self else { return }
                icon.image = vm.iconData
                if vm.loadCombinedItemsGlyph {
                    icon.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                }
                let isCombined = vm.loadCombinedItemsGlyph
                itemFileName.isHidden = isCombined
                if itemFileName.currentEditor() == nil { itemFileName.stringValue = vm.itemName ?? "" }
                count.stringValue = vm.filesAndFoldersCountString ?? ""
                count.isHidden = vm.filesAndFoldersCountString == nil

                Self.set(details, 0, type, vm.itemType)
                Self.set(details, 1, fileSystem, vm.driveFileSystem)
                Self.set(details, 2, location, vm.itemLocation)
                Self.set(details, 3, size, vm.itemSizeVisibility ? vm.itemSize ?? "" : nil)
                Self.set(details, 4, sizeOnDisk, vm.itemSizeVisibility ? vm.itemSizeOnDisk ?? "" : nil)
                Self.set(details, 5, uncompressedSize, vm.isUncompressedItemSizeVisibile ? vm.uncompressedItemSize : nil)
                sizeProgress.isHidden = !vm.itemSizeProgressVisibility
                sizeOnDiskProgress.isHidden = !vm.itemSizeOnDiskProgressVisibility
                Self.set(details, 7, created, vm.itemCreatedTimestamp)
                Self.set(details, 8, modified, vm.itemModifiedTimestamp)
                Self.set(details, 9, accessed, vm.itemAccessedTimestamp)
                let hasDates = [vm.itemCreatedTimestamp, vm.itemModifiedTimestamp, vm.itemAccessedTimestamp].contains { $0 != nil }
                details.row(at: 6).isHidden = !hasDates
                let app = vm.opensWithApplicationEditedValue
                opensWith.stringValue = app.map { FileManager.default.displayName(atPath: $0.path) } ?? ""
                details.row(at: 10).isHidden = baseProperties is FileProperties == false || !vm.lastSeparatorVisibility
                details.row(at: 11).isHidden = baseProperties is FileProperties == false

                cleanup.isHidden = !vm.cleanupVisibility
                format.isHidden = !vm.formatVisibility
                security.isHidden = !vm.isDownloadedFile
                unblock.state = vm.isUnblockFileSelected ? .on : .off
                attributes.isHidden = !vm.itemAttributesVisibility || baseProperties is DriveProperties
                readOnlyCard.isHidden = !isReadOnlyApplicable
                Self.setState(readOnly, vm.isReadOnlyEditedValue)
                Self.setState(hidden, vm.isHiddenEditedValue)
                Self.setState(locked, vm.isLockedEditedValue)
                compressedCard.isHidden = vm.isContentCompressed != true
                compressed.state = .on
            }
            updateDateDisplayTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                // Reassign values to update date display
                MainActor.assumeIsolated {
                    vm.itemCreatedTimestampReal = vm.itemCreatedTimestampReal
                    vm.itemModifiedTimestampReal = vm.itemModifiedTimestampReal
                    vm.itemAccessedTimestampReal = vm.itemAccessedTimestampReal
                }
            }
        }

        private func makeDriveDetails() -> NSView {
            let vm = viewModel
            let ring = StorageRing()
            ring.valueRingThickness = 10
            ring.trackRingThickness = 6
            NSLayoutConstraint.activate([ring.widthAnchor.constraint(equalToConstant: 96), ring.heightAnchor.constraint(equalToConstant: 96)])
            let used = PropertiesStyles.propertyValue()
            let free = PropertiesStyles.propertyValue()
            let capacity = PropertiesStyles.propertyValue()
            let grid = PropertiesStyles.grid([
                [PropertiesStyles.propertyName("PropertiesDriveUsedSpace.Text"), used],
                [PropertiesStyles.propertyName("PropertiesDriveFreeSpace.Text"), free],
                [PropertiesStyles.propertyName("PropertiesDriveCapacity.Text"), capacity]
            ])
            let stack = NSStackView(views: [ring, grid])
            stack.spacing = 24
            stack.alignment = .centerY
            PropertiesStyles.observe(stack) {
                stack.isHidden = vm.driveCapacityValue == nil
                ring.value = vm.drivePercentageValue
                used.stringValue = vm.driveUsedSpaceLongSize ?? ""
                free.stringValue = vm.driveFreeSpaceLongSize ?? ""
                capacity.stringValue = vm.driveCapacityLongSize ?? ""
            }
            return stack
        }

        override func saveChangesAsync() async -> Bool {
            do {
                switch baseProperties {
                case let properties as DriveProperties: try saveDrive(properties.drive)
                case let properties as CombinedProperties: try saveCombined(properties.list)
                case let properties as FileProperties: try await saveBase(properties.item)
                case let properties as FolderProperties: try await saveBase(properties.item)
                default: break
                }
                await appInstance.refreshIfNoWatcherExistsAsync()
                return true
            } catch {
                if let window { presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil) }
                return false
            }
        }

        private func getNewName() -> String? {
            viewModel.itemName = itemFileName.stringValue
            let newName = itemFileName.stringValue.trimmingCharacters(in: .whitespaces)
            return newName.isEmpty || newName == viewModel.originalItemName ? nil : newName
        }

        // macOS: SetVolumeLabel -> the volume name resource value, which renames the mounted volume.
        private func saveDrive(_ drive: DriveItem) throws {
            guard let newName = getNewName() else { return }
            var url = URL(fileURLWithPath: drive.id, isDirectory: true)
            var values = URLResourceValues()
            values.volumeName = newName
            try url.setResourceValues(values)
            viewModel.originalItemName = newName
        }

        private func saveCombined(_ items: [ListedItem]) throws {
            let vm = viewModel
            for path in items.compactMap(\.itemPath) {
                try BaseProperties.setAttributes(
                    path, isReadOnly: vm.isReadOnlyEditedValue == vm.isReadOnly ? nil : vm.isReadOnlyEditedValue,
                    isHidden: vm.isHiddenEditedValue == vm.isHidden ? nil : vm.isHiddenEditedValue,
                    isLocked: vm.isLockedEditedValue == vm.isLocked ? nil : vm.isLockedEditedValue)
            }
        }

        private func saveBase(_ item: ListedItem) async throws {
            let vm = viewModel
            let itemPath = try item.getRequiredPath()
            try BaseProperties.setAttributes(
                itemPath, isReadOnly: vm.isReadOnlyEditedValue == vm.isReadOnly ? nil : vm.isReadOnlyEditedValue,
                isHidden: vm.isHiddenEditedValue == vm.isHidden ? nil : vm.isHiddenEditedValue,
                isLocked: vm.isLockedEditedValue == vm.isLocked ? nil : vm.isLockedEditedValue)
            vm.isReadOnly = vm.isReadOnlyEditedValue
            vm.isHidden = vm.isHiddenEditedValue
            vm.isLocked = vm.isLockedEditedValue
            if vm.isUnblockFileSelected { BaseProperties.removeQuarantine(itemPath) }
            if let app = vm.opensWithApplicationEditedValue, app != vm.opensWithApplication {
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenFileAt: URL(fileURLWithPath: itemPath))
                vm.opensWithApplication = app
            }
            guard var newName = getNewName() else { return }
            // The name field omits the extension when extensions are hidden, as the file list does.
            if let raw = item.itemNameRaw, raw != item.name, !(raw as NSString).pathExtension.isEmpty {
                newName += "." + (raw as NSString).pathExtension
            }
            let oldName = (itemPath as NSString).lastPathComponent
            let itemType = try await StorageHelpers.getTypeFromPath(itemPath)
            try await FilesystemOperations.renameAsync(itemPath, newName)
            if oldName != newName {
                let destination = ((itemPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(newName)
                Ioc.default.getService(StorageHistoryWrapper.self)?.record(.rename,
                    source: [StorageHelpers.fromPathAndType(itemPath, itemType)],
                    destination: [StorageHelpers.fromPathAndType(destination, itemType)])
            }
            vm.originalItemName = vm.itemName
        }

        // macOS: the Windows "Opens with" Change button -> an application chooser setting this file's default app.
        @objc private func changeOpensWith() {
            guard let window else { return }
            let panel = NSOpenPanel()
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
            panel.beginSheetModal(for: window) { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                self?.viewModel.opensWithApplicationEditedValue = url
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if itemFileName.stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
                itemFileName.stringValue = viewModel.originalItemName ?? viewModel.itemName ?? ""
            }
        }

        override func dispose() {
            super.dispose()
            updateDateDisplayTimer?.invalidate()
        }

        private func onToggle(_ checkBox: NSButton, _ handler: @escaping (Bool?) -> Void) {
            let target = CheckBoxTarget { handler($0.state == .mixed ? nil : $0.state == .on) }
            checkBox.target = target
            checkBox.action = #selector(CheckBoxTarget.toggled(_:))
            checkBoxTargets.append(target)
        }

        private var checkBoxTargets: [CheckBoxTarget] = []

        private static func checkBox(_ resourceKey: String) -> NSButton {
            let checkBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            checkBox.setAccessibilityLabel(resourceKey.getLocalizedResource())
            return checkBox
        }

        private static func setState(_ checkBox: NSButton, _ value: Bool?) {
            // A mixed selection starts in the mixed state; once clicked it toggles between on and off.
            checkBox.allowsMixedState = value == nil
            checkBox.state = value.map { $0 ? .on : .off } ?? .mixed
        }

        private static func progress() -> NSProgressIndicator {
            let progress = NSProgressIndicator()
            progress.style = .spinning
            progress.controlSize = .small
            progress.startAnimation(nil)
            return progress
        }

        private static func row(_ views: NSView...) -> NSStackView {
            let row = NSStackView(views: views)
            row.spacing = 8
            row.alignment = .firstBaseline
            return row
        }

        private static func set(_ grid: NSGridView, _ row: Int, _ label: NSTextField, _ value: String?) {
            label.stringValue = value ?? ""
            grid.row(at: row).isHidden = value == nil || value?.isEmpty == true && row != 3 && row != 4
        }
    }
}

private final class CheckBoxTarget: NSObject {
    let handler: (NSButton) -> Void
    init(_ handler: @escaping (NSButton) -> Void) { self.handler = handler }
    @objc func toggled(_ sender: NSButton) { handler(sender) }
}
