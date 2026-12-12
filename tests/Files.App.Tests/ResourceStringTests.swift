// Copyright (c) Files Community
// Licensed under the MIT License.

import Testing
@testable import FilesApp

@Test func localizedStringLookup() {
    #expect("Home".getLocalizedResource(localization: "en") == "Home")
    #expect("NavToolbarSelectionOptions/Label".getLocalizedResource(localization: "en") == "Select")
}
