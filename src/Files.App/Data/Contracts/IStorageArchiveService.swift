// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

enum ArchiveExtractionDestination {
    case choose, here, smart, childFolder
}

@MainActor
protocol IStorageArchiveService: AnyObject {
    func compressAsync(_ paths: [String], into directory: URL, name: String, format: ArchiveFormats?) async throws
    func decompressAsync(_ paths: [String], in page: any IShellPage, destination: ArchiveExtractionDestination) async throws
}
