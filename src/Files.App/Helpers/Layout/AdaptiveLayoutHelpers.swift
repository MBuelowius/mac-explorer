// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import UniformTypeIdentifiers

@MainActor
enum AdaptiveLayoutHelpers {
    // macOS: desktop.ini and Windows media extensions -> content types of enumerated local files.
    static func layout(for items: [ListedItem]) -> LayoutTypes {
        let mediaCount = items.count { item in
            guard !item.isFolder, let path = item.itemPath,
                  let type = UTType(filenameExtension: (path as NSString).pathExtension) else { return false }
            return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .audio)
        }
        return mediaCount * 5 > items.count * 3 ? .grid : .details
    }
}
