// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public struct ThemedIconStyle: Decodable, Sendable {
    public let iconSize: CGFloat
    public let width: CGFloat
    public let height: CGFloat
    public let outlineIconData: String
    public let filledIconData: String
    public let layers: [ThemedIconLayer]

    public static let styles: [String: Self] = {
        let decoder = JSONDecoder()
        return ThemedIconStyles.documents.reduce(into: [:]) { styles, document in
            do {
                let entries = try decoder.decode([String: Self].self, from: Data(document.utf8))
                styles.merge(entries) { _, _ in preconditionFailure("Duplicate ThemedIcon style") }
            } catch {
                preconditionFailure("Invalid generated ThemedIcon data: \(error)")
            }
        }
    }()

    public static func named(_ key: String) -> Self? {
        styles[key] ?? styles["App.ThemedIcons.\(key)"]
    }
}
