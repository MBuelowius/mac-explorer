// Copyright (c) Files Community
// Licensed under the MIT License.

extension String {
    func getLocalizedResource(localization: String? = nil) -> String {
        ResourceString.getString(self, localization: localization)
    }
}
