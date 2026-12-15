// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

final class DrivesWidgetViewModel: BaseWidgetViewModel {
    private let drives = Ioc.default.getRequiredService(DrivesViewModel.self)
    private(set) var items: [WidgetDriveCardItem] = []

    override init(shell: BaseShellPage) {
        super.init(shell: shell)
        observeDrives()
    }

    override func refreshWidgetAsync() async {
        do { try await drives.updateDrivesAsync() }
        catch { logRefreshError(error) }
    }

    private func observeDrives() {
        let volumes = withObservationTracking {
            drives.drives.filter { $0.type != .network && $0.type != .virtualDrive }
                .map { drive in _ = drive.percentageUsed; return drive }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeDrives() }
        }
        let current = Dictionary(uniqueKeysWithValues: items.map { (ObjectIdentifier($0.drive), $0) })
        items = volumes.map { current[ObjectIdentifier($0)] ?? WidgetDriveCardItem($0) }
        changed.send()
    }

    func itemMenu(_ item: WidgetDriveCardItem) -> NSMenu {
        let menu = buildItemContextMenu(item, isFolder: true, allowsTerminal: true)
        endGroup(menu)
        if item.drive.isRemovable {
            addMenuItem("Eject", icon: "Actions.Eject", to: menu) { [weak self] in
                // macOS: Win32 device ejection -> NSWorkspace volume ejection.
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: item.drive.id)) }
                catch { self?.showError(error) }
            }
        }
        if item.showStorageSettings {
            addMenuItem("MacOS.OpenStorageSettings", icon: "Settings", to: menu) { [weak self] in self?.openStorageSettings() }
        }
        return menu
    }

    func openStorageSettings() {
        // macOS: Windows Storage Sense -> System Settings > General > Storage.
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!
        if !NSWorkspace.shared.open(url) { showError(CocoaError(.featureUnsupported)) }
    }
}
