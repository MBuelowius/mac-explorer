import Foundation
import Testing
@testable import ExplorerCore

struct SavedTabMetadataTests {
    @Test(arguments: ["isSelected", "isActive", "isMiniaturized"])
    func malformedSelectionMetadataPreservesValidSession(_ key: String) throws {
        let original = SavedTab(path: "/fixture", options: BrowseOptions(), icons: true,
                                companionPath: "/companion", viewMode: "tiles",
                                isSelected: true, isActive: true, isMiniaturized: false)
        let encoded = try JSONEncoder().encode(original)
        let baseline = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for malformed: Any in ["invalid", 1, [true], ["invalid": true], NSNull()] {
            var object = baseline
            object[key] = malformed
            let decoded = try JSONDecoder().decode([SavedTab].self, from: JSONSerialization.data(withJSONObject: [object]))
            let tab = try #require(decoded.first)
            #expect(tab.path == original.path)
            #expect(tab.companionPath == original.companionPath)
            #expect(tab.options == original.options)
            #expect(tab.icons == original.icons)
            #expect(tab.viewMode == original.viewMode)
            #expect(tab.isSelected == (key == "isSelected" ? nil : true))
            #expect(tab.isActive == (key == "isActive" ? nil : true))
            #expect(tab.isMiniaturized == (key == "isMiniaturized" ? nil : false))
        }
    }

    @Test(arguments: ["icons", "options", "companionOptions", "paneVertical"])
    func existingSessionFieldsKeepTheirDecodeValidation(_ key: String) throws {
        let original = SavedTab(path: "/fixture", options: BrowseOptions(), icons: true)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        object[key] = "invalid"
        let data = try JSONSerialization.data(withJSONObject: [object])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([SavedTab].self, from: data) }
    }
}
