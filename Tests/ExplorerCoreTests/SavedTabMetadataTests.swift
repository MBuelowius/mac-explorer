import Foundation
import Testing
@testable import ExplorerCore

struct SavedTabMetadataTests {
    @Test func companionHomePresenceIsExplicitAndDoesNotChangeLegacyMissingPathMeaning() throws {
        let home = SavedTab(path: nil, options: BrowseOptions(), icons: false, companionOptions: BrowseOptions(), companionIsHome: true)
        let encoded = try JSONEncoder().encode(home)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["companionIsHome"] as? Bool == true)
        #expect(object["companionPath"] == nil && object["companionScopedTag"] == nil)
        #expect(try JSONDecoder().decode(SavedTab.self, from: encoded).companionIsHome == true)
        let legacy = SavedTab(path: nil, options: BrowseOptions(), icons: false, companionOptions: BrowseOptions())
        #expect(try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(legacy)).companionIsHome == nil)
    }

    @Test func scopedDescriptorsRoundTripBothPanesWithoutRuntimeStateOrLegacyPaths() throws {
        let a = try ScopedTagLocation(tag: " Work ", roots: [URL(fileURLWithPath: "/one"), URL(fileURLWithPath: "/two")])
        let b = try ScopedTagLocation(tag: "Other", roots: [URL(fileURLWithPath: "/three")])
        var original = SavedTab(path: "/old", options: BrowseOptions(), icons: false, companionPath: "/old-companion", scopedTag: a, companionScopedTag: b)
        original.path = "/must-not-encode"
        original.companionPath = "/must-not-encode-either"
        let encoded = try JSONEncoder().encode(original)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["path"] == nil)
        #expect(object["companionPath"] == nil)
        let descriptor = try #require(object["scopedTag"] as? [String: Any])
        #expect(Set(descriptor.keys) == ["tag", "rootPaths"])
        #expect(descriptor["tag"] as? String == " Work ")
        #expect(descriptor["rootPaths"] as? [String] == ["/one", "/two"])
        let decoded = try JSONDecoder().decode(SavedTab.self, from: encoded)
        #expect(decoded.scopedTag == a)
        #expect(decoded.companionScopedTag == b)
        #expect(decoded.scopedTagRestorationError == nil)
    }

    @Test func validSavedDescriptorWinsConflictingLegacyPaths() throws {
        let scope = try ScopedTagLocation(tag: "Work", roots: [URL(fileURLWithPath: "/explicit")])
        let original = SavedTab(path: nil, options: BrowseOptions(), icons: true, scopedTag: scope, companionScopedTag: scope)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        object["path"] = "/legacy"
        object["companionPath"] = "/legacy-companion"
        let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.path == nil && decoded.companionPath == nil)
        #expect(decoded.scopedTag == scope && decoded.companionScopedTag == scope)
    }

    @Test(arguments: ["scopedTag", "companionScopedTag"])
    func malformedOptionalScopeDoesNotDiscardOtherRoutesOrTabs(_ key: String) throws {
        let original = SavedTab(path: "/primary", options: BrowseOptions(), icons: false, companionPath: "/secondary", viewMode: "tiles", companionOptions: BrowseOptions())
        let baseline = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        let malformed: [Any] = [true, "invalid", ["tag": "Work"], ["tag": "", "rootPaths": ["/valid"]],
            ["tag": "Work", "rootPaths": []], ["tag": "Work", "rootPaths": ["/valid", "relative"]],
            ["tag": "Work", "rootPaths": ["/valid", "file:///remote"]], ["tag": "Work", "rootPaths": ["/valid", 7]]]
        for value in malformed {
            var object = baseline
            object[key] = value
            let decoded = try JSONDecoder().decode([SavedTab].self, from: JSONSerialization.data(withJSONObject: [object, baseline]))
            #expect(decoded.count == 2)
            #expect(decoded[1].path == "/primary" && decoded[1].companionPath == "/secondary")
            #expect(decoded[0].viewMode == "tiles")
            if key == "scopedTag" {
                #expect(decoded[0].path == nil && decoded[0].scopedTag == nil)
                #expect(decoded[0].scopedTagRestorationError != nil)
                #expect(decoded[0].companionPath == "/secondary")
            } else {
                #expect(decoded[0].companionPath == nil && decoded[0].companionScopedTag == nil)
                #expect(decoded[0].companionScopedTagRestorationError != nil)
                #expect(decoded[0].path == "/primary")
            }
        }
    }

    @Test func legacyJSONAndRawPresentationValuesSurviveAbsentOrNullScopes() throws {
        let original = SavedTab(path: "/folder", options: BrowseOptions(), icons: true, companionPath: "/second", viewMode: "tiles", iconGrouping: "dateCreated", companionViewMode: "list", companionIconGrouping: "folderPath", groupDirection: "descending", groupDateUnit: "month")
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        for nullScopes in [false, true] {
            if nullScopes { object["scopedTag"] = NSNull(); object["companionScopedTag"] = NSNull() }
            let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(decoded.path == original.path && decoded.companionPath == original.companionPath)
            #expect(decoded.options == original.options && decoded.icons == original.icons)
            #expect(decoded.iconGrouping == "dateCreated" && decoded.companionIconGrouping == "folderPath")
            #expect(decoded.viewMode == "tiles" && decoded.companionViewMode == "list")
            #expect(decoded.groupDirection == "descending" && decoded.groupDateUnit == "month")
            #expect(decoded.scopedTag == nil && decoded.scopedTagRestorationError == nil)
            #expect(decoded.companionScopedTag == nil && decoded.companionScopedTagRestorationError == nil)
        }
    }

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
