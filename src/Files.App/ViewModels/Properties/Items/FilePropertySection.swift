// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared

// This type is used for grouping file properties into sections so that it can be used as a grouped list data source
@MainActor
struct FilePropertySection {
    let key: String
    var properties: [FileProperty]

    var title: String { key.getLocalizedResource() }
    var priority: Int { DetailsLayoutColumnGroups.getOrder(key) }

    // Groups the properties that have a value or can be edited, keeping an empty media section for media files.
    static func group(_ list: [FileProperty], fileExtension: String?) -> [FilePropertySection] {
        var sections: [FilePropertySection] = []
        for property in list where !(property.value == nil && property.isReadOnly) {
            let key = property.sectionResource ?? "Other"
            if let index = sections.firstIndex(where: { $0.key == key }) {
                sections[index].properties.append(property)
            } else {
                sections.append(FilePropertySection(key: key, properties: [property]))
            }
        }
        return sections
            .filter { section in
                section.properties.contains { $0.value != nil } || isSectionApplicableForEmpty(section.key, fileExtension)
            }
            .sorted { $0.priority < $1.priority }
    }

    // Display only the sections that all files have; a property whose values differ shows "(multiple values)".
    static func combine(_ queries: [[FilePropertySection]]) -> [FilePropertySection] {
        guard var sections = queries.first else { return [] }
        let keys = queries.dropFirst().reduce(Set(sections.map(\.key))) { $0.intersection($1.map(\.key)) }
        sections = sections.filter { keys.contains($0.key) }
        for index in sections.indices {
            let others = queries.compactMap { $0.first { $0.key == sections[index].key } }.flatMap(\.properties)
            for propertyIndex in sections[index].properties.indices {
                var property = sections[index].properties[propertyIndex]
                let values = others.filter { $0.property == property.property }.map(\.value)
                if property.property == "System.Media.Duration" {
                    property.value = values.compactMap { $0 as? Double }.reduce(0, +)
                } else if Set(values.map { $0.map { "\($0)" } }).count > 1 {
                    property.value = property.isReadOnly ? "MultipleValues".getLocalizedResource() : nil
                }
                sections[index].properties[propertyIndex] = property
            }
        }
        return sections
    }

    static func isSectionApplicableForEmpty(_ sectionResource: String?, _ fileExtension: String?) -> Bool {
        switch sectionResource {
        case "PropertySectionAudio": FileExtensionHelpers.isAudioFile(fileExtension)
        case "PropertySectionImage": FileExtensionHelpers.isImageFile(fileExtension)
        case "PropertySectionVideo": FileExtensionHelpers.isVideoFile(fileExtension)
        default: false
        }
    }
}
