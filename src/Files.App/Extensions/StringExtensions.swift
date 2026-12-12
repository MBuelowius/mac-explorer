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
        getLocalizedFormatResource([count])
    }

    func getLocalizedFormatResource(_ counts: [Int]) -> String {
        var result = getLocalizedResource()
        let pattern = /\{(\d+),\s*plural,\s*((?:[\w=]+\s*\{[^{}]*\}\s*)+)\}/
        let alternatives = /([\w=]+)\s*\{([^{}]*)\}/
        for match in result.matches(of: pattern).reversed() {
            guard let index = Int(match.1), counts.indices.contains(index) else { continue }
            let count = counts[index]
            let forms = Dictionary(match.2.matches(of: alternatives).map { (String($0.1), String($0.2)) },
                                   uniquingKeysWith: { first, _ in first })
            let form = forms["=\(count)"] ?? forms[count == 1 ? "one" : "other"] ?? forms["other"] ?? ""
            result.replaceSubrange(match.range, with: form.replacingOccurrences(of: "#", with: count.formatted()))
        }
        for (index, count) in counts.enumerated() {
            result = result.replacingOccurrences(of: "{\(index)}", with: count.formatted())
            result = result.replacingOccurrences(of: "{\(index), number}", with: count.formatted())
        }
        return result
    }
}
