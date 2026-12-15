// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesShared
import MapKit

@MainActor
class BasePreviewModel {
    private let infoPaneSettingsService = Ioc.default.getRequiredService(IInfoPaneSettingsService.self)

    static let logger = FileLoggerProvider().createLogger("InfoPane")

    let item: ListedItem

    // macOS: the WinRT BaseStorageFile -> the item's file URL, read with Foundation off the main actor.
    var previewFile: URL {
        get throws {
            guard let path = item.itemPath else { throw CocoaError(.fileNoSuchFile) }
            return URL(fileURLWithPath: path)
        }
    }

    var fileImage: NSImage?

    init(_ item: ListedItem) {
        self.item = item
    }

    @concurrent
    nonisolated static func readFileAsTextAsync(_ file: URL, maxLength: Int = 10 * 1024 * 1024) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxLength) ?? Data()
        if let text = String(data: data, encoding: .utf8) { return text }
        // macOS: WinRT's encoding detection -> Foundation's, which also reads UTF-16 and legacy code pages.
        var converted: NSString?
        _ = NSString.stringEncoding(for: data, encodingOptions: [:], convertedString: &converted, usedLossyConversion: nil)
        return converted.map { $0 as String } ?? String(decoding: data, as: UTF8.self)
    }

    // Call this function when you are ready to load the preview and details.
    func loadAsync() async throws {
        let details = try await loadPreviewAndDetailsAsync()
        var detailsFull: [FileProperty] = []
        if infoPaneSettingsService.selectedTab == .details {
            // Add the details from the preview function, then the system file properties
            detailsFull = details + (await getSystemFilePropertiesAsync() ?? [])
        }
        try Task.checkCancellation()
        item.fileDetails = detailsFull
    }

    // Override this and place the code to load the file preview here. The details it returns (eg. word count) are
    // displayed before the system file properties.
    func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        fileImage = await Self.loadThumbnailAsync(item.itemPath)
        return []
    }

    // Constants.ShellIconSizes.Jumbo
    static func loadThumbnailAsync(_ path: String?) async -> NSImage? {
        guard let path else { return nil }
        let size = CGSize(width: 256, height: 256)
        if let thumbnail = try? await FileThumbnailHelper.getThumbnailAsync(URL(fileURLWithPath: path), size: size, scale: 2) {
            return thumbnail
        }
        return try? await FileThumbnailHelper.getIconAsync(path)
    }

    static func getFileProperty(_ nameResource: String, _ value: (any Sendable)?) -> FileProperty {
        FileProperty(nameResource: nameResource, value: value)
    }

    private func getSystemFilePropertiesAsync() async -> [FileProperty]? {
        guard !item.isShortcut, let path = item.itemPath else { return nil }
        let tags = item.fileTagsUI?.compactMap(\.name)
        var list = await FileProperty.retrieveAndInitializePropertiesAsync(path)
        func value(_ property: String) -> Double? { list.first { $0.property == property }?.value as? Double }
        if let address = list.firstIndex(where: { $0.id == "address" }),
           let latitude = value("System.GPS.LatitudeDecimal"), let longitude = value("System.GPS.LongitudeDecimal") {
            list[address].value = await Self.getAddressFromCoordinatesAsync(latitude, longitude)
        }
        // Adds the value for the file tag
        if let fileTag = list.firstIndex(where: { $0.id == "filetag" }) {
            list[fileTag].value = tags.map { $0.joined(separator: ",") }
        }
        return list.filter { $0.valueText != nil }
    }

    // macOS: LocationHelpers' Bing Maps lookup -> MapKit reverse geocoding.
    private static func getAddressFromCoordinatesAsync(_ latitude: Double, _ longitude: Double) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: latitude, longitude: longitude)) else { return nil }
        return try? await request.mapItems.first?.address?.fullAddress
    }
}
