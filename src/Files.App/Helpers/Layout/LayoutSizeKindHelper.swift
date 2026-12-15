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

    @MainActor
    static func getIconSize(_ layout: LayoutTypes, settings: any ILayoutSettingsService) -> CGFloat {
        let rowSizes: [CGFloat] = [16, 16, 20, 24, 32]
        switch layout {
        case .list: return rowSizes[settings.listViewSize.rawValue - 1]
        case .columns: return rowSizes[settings.columnsViewSize.rawValue - 1]
        case .cards: return [64, 64, 80, 96][settings.cardsViewSize.rawValue - 1]
        case .grid:
            if settings.gridViewSize == .small { return 96 }
            return settings.gridViewSize.rawValue <= GridViewSizeKind.large.rawValue ? 128 : 256
        default: return rowSizes[settings.detailsViewSize.rawValue - 1]
        }
    }
}
