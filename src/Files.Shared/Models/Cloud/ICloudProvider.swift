// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public protocol ICloudProvider {
    var id: CloudProviders { get }
    var name: String? { get }
    var syncFolder: String? { get }
    var iconData: Data? { get }

    func equals(_ other: (any ICloudProvider)?) -> Bool
}
