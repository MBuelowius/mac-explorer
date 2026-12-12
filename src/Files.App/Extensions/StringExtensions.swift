// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

extension String {
    func getLocalizedResource(localization: String? = nil) -> String {
        ResourceString.getString(self, localization: localization)
    }
}

extension String {
    func getLocalizedFormatResource(_ argument: String) -> String {
        getLocalizedResource().replacingOccurrences(of: "{0}", with: argument)
    }

    func getLocalizedFormatResource(_ count: Int) -> String {
        var result = getLocalizedResource()
        let number = count.formatted()
        let pattern = /\{0,\s*plural,\s*((?:[\w=]+\s*\{[^{}]*\}\s*)+)\}/
        let alternatives = /([\w=]+)\s*\{([^{}]*)\}/
        for match in result.matches(of: pattern).reversed() {
            let forms = Dictionary(match.1.matches(of: alternatives).map { (String($0.1), String($0.2)) },
                                   uniquingKeysWith: { first, _ in first })
            let form = forms["=\(count)"] ?? forms[count == 1 ? "one" : "other"] ?? forms["other"] ?? ""
            result.replaceSubrange(match.range, with: form.replacingOccurrences(of: "#", with: number))
        }
        return result.replacingOccurrences(of: "{0}", with: number)
    }
}
