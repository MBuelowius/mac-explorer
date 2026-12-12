// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
final class FileTagsDatabase {
    private let database: ServerSettingsDatabase
    private let serializer = DefaultJsonSettingsSerializer()

    // macOS: the Windows registry tag index -> a local path-to-UID index for app-wide lookups.
    init(directory: URL) {
        database = ServerSettingsDatabase(fileName: "file-tag-index.json", directory: directory)
    }

    func getAll() throws -> [String: [String]] {
        try database.exportSettings()["TaggedFiles"].map {
            try serializer.deserializeFromElement([String: [String]].self, $0)
        } ?? [:]
    }

    func setTags(_ path: String, _ tags: [String]) throws {
        guard database.update({ settings in
            var items = try settings["TaggedFiles"].map {
                try serializer.deserializeFromElement([String: [String]].self, $0)
            } ?? [:]
            items[path] = tags.isEmpty ? nil : tags
            settings["TaggedFiles"] = try serializer.serializeToElement(items)
        }) else { throw CocoaError(.fileWriteUnknown) }
    }
}
