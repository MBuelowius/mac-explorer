// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

enum ResourceString {
    private static let table = "Resources"
    private static let missing = "\u{E000}"
    private static let developmentBundle = Bundle.module.url(forResource: "en", withExtension: "lproj")
        .flatMap(Bundle.init(url:))

    // macOS: WinUI's ResourceLoader and resource-map qualifiers -> Foundation's localized SwiftPM bundle.
    static func getString(_ name: String, localization: String? = nil) -> String {
        let key = name.replacingOccurrences(of: "/", with: ".")
        let bundle: Bundle
        if let localization,
           let url = Bundle.module.url(forResource: localization, withExtension: "lproj"),
           let localizedBundle = Bundle(url: url) {
            bundle = localizedBundle
        } else {
            bundle = Bundle.module
        }

        let value = bundle.localizedString(forKey: key, value: missing, table: table)
        if value != missing {
            return value
        }

        guard let developmentBundle else {
            return ""
        }
        let fallback = developmentBundle.localizedString(forKey: key, value: missing, table: table)
        return fallback == missing ? "" : fallback
    }
}
