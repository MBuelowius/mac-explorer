// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: WinRT property bags -> typed URL resource keys and values.
protocol BaseStorageItemExtraProperties: Sendable {
    func retrievePropertiesAsync(_ propertiesToRetrieve: Set<URLResourceKey>) async throws -> URLResourceValues
}

enum StorageItemTypes: Sendable {
    case file, folder
}
