// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum ToolbarSizes: Sendable {
    case small, medium, large

    var buttonSize: NSSize {
        switch self {
        case .small: .init(width: 32, height: 32)
        case .medium: .init(width: 32, height: 40)
        case .large: .init(width: 40, height: 40)
        }
    }
}
