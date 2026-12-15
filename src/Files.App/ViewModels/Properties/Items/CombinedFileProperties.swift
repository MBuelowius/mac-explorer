// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
final class CombinedFileProperties: CombinedProperties, IFileProperties {
    func getSystemFilePropertiesAsync() async {
        let paths = list.compactMap(\.itemPath)
        var queries: [[FilePropertySection]] = []
        for (item, path) in zip(list, paths) {
            let properties = await FileProperty.retrieveAndInitializePropertiesAsync(path, forPreviewPane: false)
            queries.append(FilePropertySection.group(properties, fileExtension: item.fileExtension))
        }
        viewModel.propertySections = FilePropertySection.combine(queries)
    }

    func syncPropertyChangesAsync() async throws {
        try FileProperty.save(viewModel.propertySections.flatMap(\.properties), to: list.compactMap(\.itemPath))
    }
}
