// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct AppLanguageItem: Equatable {
    let code: String
    let name: String

    // An empty code is the "Use system setting" entry.
    init(_ code: String) {
        self.code = code
        name = code.isEmpty ? "UseSystemSetting".getLocalizedResource() : Locale(identifier: code).localizedString(forIdentifier: code) ?? code
    }
}

// macOS: ApplicationLanguages.PrimaryLanguageOverride -> this app's AppleLanguages default, which Foundation reads at
// launch; like upstream, the change applies after the restart the General page offers.
@MainActor
enum AppLanguageHelper {
    private static let overrideKey = "AppleLanguages"

    static let supportedLanguages: [AppLanguageItem] = [AppLanguageItem("")]
        + Bundle.module.localizations.filter { $0 != "Base" }.map { AppLanguageItem($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    static private(set) var preferredLanguage: AppLanguageItem = {
        // Only the app's own domain is an override; AppleLanguages also resolves from the global domain.
        let current = Bundle.main.bundleIdentifier
            .flatMap { UserDefaults.standard.persistentDomain(forName: $0)?[overrideKey] as? [String] }?.first
        return supportedLanguages.dropFirst().first { $0.code == current } ?? supportedLanguages[0]
    }()

    static func tryChange(_ index: Int) -> Bool {
        guard supportedLanguages.indices.contains(index), preferredLanguage != supportedLanguages[index] else { return false }
        preferredLanguage = supportedLanguages[index]
        if index == 0 { UserDefaults.standard.removeObject(forKey: overrideKey) }
        else { UserDefaults.standard.set([preferredLanguage.code], forKey: overrideKey) }
        return true
    }
}
