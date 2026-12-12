// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

@MainActor
public final class MacOSDriveManager {
    public static let `default` = MacOSDriveManager()

    public let deviceAdded = PassthroughSubject<DeviceEventArgs, Never>()
    public let deviceRemoved = PassthroughSubject<DeviceEventArgs, Never>()
    public let deviceInserted = PassthroughSubject<DeviceEventArgs, Never>()
    public let deviceEjected = PassthroughSubject<DeviceEventArgs, Never>()

    private var subscriptions: [AnyCancellable] = []

    // macOS: drive letters and shell volume notifications -> FileManager mount URLs and NSWorkspace mount events.
    public func start() {
        guard subscriptions.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        subscriptions = [
            center.publisher(for: NSWorkspace.didMountNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] notification in
                    guard let event = Self.deviceEvent(notification) else { return }
                    self?.deviceAdded.send(event)
                    self?.deviceInserted.send(event)
                },
            center.publisher(for: NSWorkspace.didUnmountNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] notification in
                    guard let event = Self.deviceEvent(notification) else { return }
                    self?.deviceRemoved.send(event)
                    self?.deviceEjected.send(event)
                }
        ]
    }

    public func stop() { subscriptions = [] }

    @concurrent
    public static func mountedVolumeURLs(network: Bool? = nil) async throws -> [URL] {
        try Task.checkCancellation()
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeLocalizedNameKey, .volumeIsLocalKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        try Task.checkCancellation()
        guard let network else { return volumes }
        return try volumes.filter { url in
            try Task.checkCancellation()
            let local = try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal
            return local == !network
        }
    }

    private nonisolated static func deviceEvent(_ notification: Notification) -> DeviceEventArgs? {
        guard let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return nil }
        let name = notification.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String
        return DeviceEventArgs(deviceName: name ?? url.lastPathComponent, deviceId: url.path)
    }
}
