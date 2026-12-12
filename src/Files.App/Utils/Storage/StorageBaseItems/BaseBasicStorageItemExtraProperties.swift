// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct BaseBasicStorageItemExtraProperties: BaseStorageItemExtraProperties {
    let url: URL

    @concurrent
    func retrievePropertiesAsync(_ propertiesToRetrieve: Set<URLResourceKey>) async throws -> URLResourceValues {
        try Task.checkCancellation()
        return try url.resourceValues(forKeys: propertiesToRetrieve)
    }
}
