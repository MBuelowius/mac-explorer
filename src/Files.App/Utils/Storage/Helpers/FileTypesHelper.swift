// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import UniformTypeIdentifiers

enum FileTypesHelper {
    // macOS: SHGetFileInfo type names -> localized Uniform Type Identifier descriptions.
    static func getLocalizedTypeName(_ fileExtension: String) -> String? {
        let suffix = fileExtension.hasPrefix(".") ? String(fileExtension.dropFirst()) : fileExtension
        guard !suffix.isEmpty else { return nil }
        return UTType(filenameExtension: suffix)?.localizedDescription
    }
}
