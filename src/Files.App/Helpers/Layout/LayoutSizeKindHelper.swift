// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

enum LayoutSizeKindHelper {
    // macOS: upstream's 24–48 pt WinUI rows -> AppKit's 24 pt table row for the default Small size, with Compact at
    // Finder's 20 pt list row. A small or large Appearance > Sidebar icon size moves the whole scale one step.
    private static let rowHeights: [CGFloat] = [18, 20, 24, 28, 32, 40, 48]

    // The Sidebar icon size AppKit applies to tables with the default row size style. Read directly: that style
    // would also restyle each cell's text field to 11 or 15 pt.
    static var userRowSizeStyle: NSTableView.RowSizeStyle {
        NSTableView.RowSizeStyle(rawValue: UserDefaults.standard.integer(forKey: "NSTableViewDefaultSizeMode")) ?? .medium
    }

    static func rowHeight(_ size: Int, style: NSTableView.RowSizeStyle = userRowSizeStyle) -> CGFloat {
        let step = style == .small ? -1 : style == .large ? 1 : 0
        return rowHeights[size + step]
    }

    static func getGridViewItemWidth(_ size: GridViewSizeKind) -> CGFloat {
        CGFloat(60 + 20 * size.rawValue)
    }

    static func getIconSize(_ zoom: LayoutZoom, size: Int) -> CGFloat {
        switch zoom {
        case .list, .columns, .details:
            return [16, 16, 20, 24, 32][size - 1]
        case .cards:
            return [64, 64, 80, 96][size - 1]
        case .grid:
            if size == GridViewSizeKind.small.rawValue { return 96 }
            return size <= GridViewSizeKind.large.rawValue ? 128 : 256
        }
    }
}
