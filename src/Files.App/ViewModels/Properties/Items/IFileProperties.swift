// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IFileProperties: AnyObject {
    var viewModel: SelectedItemsPropertiesViewModel { get }
    func getSystemFilePropertiesAsync() async
    func syncPropertyChangesAsync() async throws
    func clearPropertiesAsync() async throws
}

extension IFileProperties {
    // macOS: upstream clears each writable property one by one and collects the failures; here the only writable
    // property is the Finder comment, so clearing is one save.
    func clearPropertiesAsync() async throws {
        for section in viewModel.propertySections.indices {
            for index in viewModel.propertySections[section].properties.indices
            where !viewModel.propertySections[section].properties[index].isReadOnly {
                viewModel.propertySections[section].properties[index].value = nil
                viewModel.propertySections[section].properties[index].modified = true
            }
        }
        try await syncPropertyChangesAsync()
    }
}
