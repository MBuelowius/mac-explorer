// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

final class NetworkLocationsWidgetViewModel: BaseWidgetViewModel {
    private let network = Ioc.default.getRequiredService(INetworkService.self)
    private(set) var items: [WidgetDriveCardItem] = []

    override init(shell: BaseShellPage) {
        super.init(shell: shell)
        observeVolumes()
    }

    override func refreshWidgetAsync() async {
        do { try await network.updateMountedVolumesAsync() }
        catch { logRefreshError(error) }
    }

    private func observeVolumes() {
        // macOS: mapped drives and Network Neighborhood shortcuts -> the mounted network volumes service.
        let volumes = withObservationTracking {
            network.mountedVolumes.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
                .map { drive in _ = drive.percentageUsed; return drive }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeVolumes() }
        }
        let current = Dictionary(uniqueKeysWithValues: items.map { (ObjectIdentifier($0.drive), $0) })
        items = volumes.map { current[ObjectIdentifier($0)] ?? WidgetDriveCardItem($0) }
        changed.send()
    }

    func itemMenu(_ item: WidgetDriveCardItem) -> NSMenu {
        let menu = buildItemContextMenu(item, isFolder: true)
        endGroup(menu)
        addMenuItem("Eject", icon: "Actions.Eject", to: menu) { [weak self] in
            guard let self else { return }
            do { try network.disconnectNetworkDrive(item.drive) }
            catch { showError(error) }
        }
        return menu
    }

    func disableWidget() {
        settings.showNetworkLocationsWidget = false
    }

    func connectToServer() {
        activatePane()
        // macOS: Map network drive -> ICommonDialogService's server address sheet, which mounts the share.
        Task { _ = await Ioc.default.getService(ICommonDialogService.self)?.openNetworkConnectionDialog() }
    }
}
