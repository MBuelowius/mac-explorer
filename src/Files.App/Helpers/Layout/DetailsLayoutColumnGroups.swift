// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

// Provides the groups that properties are chosen from, which the property list shared with the properties window
// and the preview pane defines.
// ponytail: upstream reads PropertiesInformation.json for every Windows property; macOS offers only the built-in
// columns, so this keeps their SectionResource groups and the list's group order. Load the JSON when property
// columns are ported.
@MainActor
enum DetailsLayoutColumnGroups {
    private static let groupOrder = [
        "General", "Description", "PropertySectionMedia", "PropertySectionAudio", "PropertySectionImage",
        "PropertySectionVideo", "Document", "Storage", "Other"
    ]

    // Gets the group of the specified property, which is the last group for a property the list doesn't have.
    static func getGroup(_ id: String) -> String {
        if id == DetailsLayoutColumnIds.status { return "Storage" }
        return DetailsLayoutColumnDefinitions.isBuiltIn(id) ? "General" : "Other"
    }

    static func getOrder(_ group: String) -> Int { groupOrder.firstIndex(of: group) ?? .max }

    static func getDisplayName(_ group: String) -> String { group.getLocalizedResource() }
}
