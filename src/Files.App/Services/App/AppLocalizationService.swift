// Copyright (c) Files Community
// Licensed under the MIT License.

struct LocalizationService: ILocalizationService {
    // macOS: WinUI resource lookup -> the existing localized SwiftPM bundle.
    func localizeFromResourceKey(_ resourceKey: String) -> String {
        resourceKey.getLocalizedResource()
    }
}
