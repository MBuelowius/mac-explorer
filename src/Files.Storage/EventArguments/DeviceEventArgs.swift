// Copyright (c) Files Community
// Licensed under the MIT License.

public struct DeviceEventArgs: Sendable {
    public let deviceName: String
    public let deviceId: String

    public init(deviceName: String, deviceId: String) {
        self.deviceName = deviceName
        self.deviceId = deviceId
    }
}
