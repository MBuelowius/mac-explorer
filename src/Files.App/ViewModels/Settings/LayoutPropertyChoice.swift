// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

// Represents a property that folders can be sorted or grouped by. A class, as upstream compares choices by reference.
// builtInOption is the built-in sort or group option, or nil when the choice uses a property or Git column;
// propertyId is that column; dateUnit is the unit to group a date by, when the choice groups by one.
@MainActor
final class LayoutPropertyChoice {
    let displayName: String
    let builtInOption: Int?
    let propertyId: String
    let dateUnit: GroupByDateUnit?
    // The column of the built-in option, which decides the group the choice is listed in.
    let columnId: String?

    init(displayName: String, builtInOption: Int?, propertyId: String, dateUnit: GroupByDateUnit? = nil, columnId: String? = nil) {
        self.displayName = displayName
        self.builtInOption = builtInOption
        self.propertyId = propertyId
        self.dateUnit = dateUnit
        self.columnId = columnId
    }
}
