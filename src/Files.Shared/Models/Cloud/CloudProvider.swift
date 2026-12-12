// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public struct CloudProvider: ICloudProvider, Hashable {
    public let id: CloudProviders
    public let name: String?
    public let syncFolder: String?
    public let iconData: Data?

    public init(id: CloudProviders, name: String? = "", syncFolder: String? = "", iconData: Data? = nil) {
        self.id = id
        self.name = name
        self.syncFolder = syncFolder
        self.iconData = iconData
    }

    public func equals(_ other: (any ICloudProvider)?) -> Bool {
        guard let other else { return false }
        return id == other.id && syncFolder == other.syncFolder
    }

    public static func == (left: Self, right: Self) -> Bool {
        left.equals(right)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(syncFolder)
    }
}
